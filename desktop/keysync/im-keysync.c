/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Copyright 2026 jidouqie (https://github.com/jidouqie)
 * Part of GoldCage. Free for noncommercial use only; see LICENSE in the repository root.
 *
 * keysync — a GTK 3 input-method module that stops remote-desktop text from being lost.
 *
 * Why it exists
 *   Selkies types characters that the keyboard layout lacks (every Chinese character, for
 *   example) by binding one of ~15 spare X keycodes to that character, waiting ~26 ms, and
 *   pressing the keycode. Chrome and Electron apps (Claude Desktop) turn that key press into
 *   text through GTK's input-method context, which looks the keycode up in GDK's copy of the
 *   keymap. GDK refreshes that copy only when the app's main thread gets round to reading the
 *   keymap-change notice. When the main thread is busy for longer than the 26 ms (Electron runs
 *   the app's own JavaScript on it), the key press is translated with the old keymap: the
 *   character is lost when the keycode was spare before, or replaced by whichever character
 *   last used the keycode.
 *   A second fault: after one such stall Chrome can start reading one spare keycode as the Meta
 *   modifier, and it keeps doing so until it restarts. Text committed while that key is down is
 *   discarded, so every character Selkies puts on that keycode is lost, and the same few
 *   characters fail again and again.
 *
 * What it does
 *   It wraps GTK's default "simple" context. On a key press without Ctrl/Alt/Super it asks the
 *   X server, in one round trip, what the keycode maps to now.
 *   - A spare keycode bound to one Unicode character: the module holds the character back and
 *     commits it after the key is released and Chrome has finished with the release (an idle
 *     callback), outside the window in which Chrome discards text. The next ordinary key or
 *     chord commits held characters first, so order is kept; 300 ms without a release commits
 *     them anyway.
 *   - Any other keycode the server binds to a printable character that differs from the keyval
 *     GDK computed: the module commits that character at once.
 *   Every other key goes to the simple context unchanged.
 *
 * Use: GTK_IM_MODULE=keysync (the module registers under that id).
 * Debug: KEYSYNC_LOG=/path/file appends one line per key event the module sees.
 *        Reference trace: 1GpUc8y_kvBJhmrWOzQtSUd6
 */
#include <gtk/gtk.h>
#include <gtk/gtkimmodule.h>
#include <gdk/gdkx.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <string.h>

#define KEYSYNC_ID "keysync"

/* GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」）。 */
__attribute__((used)) static const char goldcage_notice[] =
  "GoldCage keysync module by jidouqie (Douyin: \xe5\x90\x89\xe8\xb1\x86\xe8\x8c\x84). "
  "Free and source-available. "
  "https://github.com/jidouqie/goldcage";

typedef struct {
  GtkIMContext parent;
  GtkIMContext *slave;
  GString *pending;   /* 远程桌面临时键码上的字，等这个键抬起后再提交 */
  guint flush_id;
  guint fallback_id;  /* 抬起事件没来时的兜底提交 */
  guint16 wait_kc;    /* 正在等它抬起的键码 */
} KeysyncContext;

typedef struct {
  GtkIMContextClass parent_class;
} KeysyncContextClass;

static GType keysync_context_type = 0;
static GObjectClass *parent_class = NULL;

#define KEYSYNC_CONTEXT(o) ((KeysyncContext *) (o))

/* The keysym the X server binds to `keycode` right now, when every column binds the same
 * keysym (the way Selkies and xdotool bind a spare keycode); 0 otherwise. */
static KeySym
server_single_keysym (GdkWindow *window, guint16 keycode)
{
  GdkDisplay *display;
  Display *xdisplay;
  KeySym *syms, found = NoSymbol;
  int per = 0, i;

  if (window == NULL)
    return NoSymbol;
  display = gdk_window_get_display (window);
  if (!GDK_IS_X11_DISPLAY (display))
    return NoSymbol;
  xdisplay = gdk_x11_display_get_xdisplay (display);

  gdk_x11_display_error_trap_push (display);
  syms = XGetKeyboardMapping (xdisplay, (KeyCode) keycode, 1, &per);
  gdk_x11_display_error_trap_pop_ignored (display);
  if (syms == NULL)
    return NoSymbol;

  for (i = 0; i < per; i++)
    {
      if (syms[i] == NoSymbol)
        continue;
      if (found == NoSymbol)
        found = syms[i];
      else if (syms[i] != found)
        {
          found = NoSymbol;   /* an ordinary key with distinct levels: leave it to GDK */
          break;
        }
    }
  XFree (syms);
  return found;
}

static FILE *
debug_log (void)
{
  static gboolean init = FALSE;
  static FILE *f = NULL;
  if (!init)
    {
      const char *path = g_getenv ("KEYSYNC_LOG");
      init = TRUE;
      if (path && *path)
        f = fopen (path, "a");
    }
  return f;
}

/* 把攒着的字一次提交出去 */
static void
flush_pending (KeysyncContext *self)
{
  if (self->pending->len > 0)
    {
      gchar *text = g_strdup (self->pending->str);
      FILE *log = debug_log ();
      g_string_truncate (self->pending, 0);
      if (log)
        {
          fprintf (log, "flush \"%s\"\n", text);
          fflush (log);
        }
      g_signal_emit_by_name (self, "commit", text);
      g_free (text);
    }
}

static gboolean
flush_idle (gpointer data)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (data);
  self->flush_id = 0;
  /* 卡顿后事件成批处理时，下一个临时键可能已经按下但还没抬起：这时不交，等它抬起再安排 */
  if (self->wait_kc == 0)
    flush_pending (self);
  return G_SOURCE_REMOVE;
}

static void
schedule_flush (KeysyncContext *self)
{
  if (self->flush_id == 0)
    self->flush_id = g_idle_add_full (G_PRIORITY_DEFAULT, flush_idle, g_object_ref (self), g_object_unref);
}

static gboolean
fallback_flush (gpointer data)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (data);
  self->fallback_id = 0;
  self->wait_kc = 0;
  schedule_flush (self);
  return G_SOURCE_REMOVE;
}

/*
 * Chrome / Electron 在主线程卡顿过一次之后，可能把某个临时键码永久认成修饰键（Meta）：
 * 从这个键按下到抬起之间提交的文字都会被它扔掉。所以 Unicode 临时键码上的字先攒起来，
 * 等这个键抬起、Chrome 处理完抬起事件后的空闲时刻再提交；下一个普通按键到来时也先交掉（保证顺序）；
 * 抬起事件 300 毫秒内没来就强制提交。
 */
static gboolean
keysync_filter_keypress_inner (GtkIMContext *context, GdkEventKey *event)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (context);
  const guint chord = GDK_CONTROL_MASK | GDK_MOD1_MASK | GDK_SUPER_MASK | GDK_HYPER_MASK | GDK_META_MASK;

  if (event->type == GDK_KEY_PRESS && (event->state & chord) == 0)
    {
      KeySym now = server_single_keysym (event->window, event->hardware_keycode);
      if (now >= 0x1000100 && now <= 0x110ffff)
        {
          gunichar ch = (gunichar) (now - 0x1000000);
          if (g_unichar_isprint (ch))
            {
              g_string_append_unichar (self->pending, ch);
              gtk_im_context_reset (self->slave);
              self->wait_kc = event->hardware_keycode;
              if (self->fallback_id == 0)
                self->fallback_id = g_timeout_add_full (G_PRIORITY_DEFAULT, 300, fallback_flush,
                                                        g_object_ref (self), g_object_unref);
              return TRUE;
            }
        }
      flush_pending (self);   /* 普通按键：先把攒着的字交掉，顺序不乱 */
      if (now != NoSymbol && now != event->keyval)
        {
          gunichar ch = gdk_keyval_to_unicode ((guint) now);
          if (ch != 0 && g_unichar_isprint (ch))
            {
              gchar buf[8];
              buf[g_unichar_to_utf8 (ch, buf)] = '\0';
              gtk_im_context_reset (self->slave);
              g_signal_emit_by_name (context, "commit", buf);
              return TRUE;
            }
        }
    }
  if (event->type == GDK_KEY_PRESS)
    flush_pending (self);     /* 组合键（如 Ctrl+V）同样先交掉攒着的字 */
  else if (event->type == GDK_KEY_RELEASE && self->pending->len > 0 && event->hardware_keycode == self->wait_kc)
    {
      /* 临时键码抬起了：等 Chrome 处理完这个抬起事件，再在空闲时刻提交 */
      self->wait_kc = 0;
      if (self->fallback_id != 0)
        {
          g_source_remove (self->fallback_id);
          self->fallback_id = 0;
        }
      schedule_flush (self);
    }
  return gtk_im_context_filter_keypress (self->slave, event);
}


static gboolean
keysync_filter_keypress (GtkIMContext *context, GdkEventKey *event)
{
  gboolean handled = keysync_filter_keypress_inner (context, event);
  FILE *log = debug_log ();
  if (log)
    {
      fprintf (log, "%s kc=%u keyval=0x%x state=0x%x now=0x%lx -> %s\n",
               event->type == GDK_KEY_PRESS ? "press" : "release", event->hardware_keycode, event->keyval,
               event->state, (unsigned long) server_single_keysym (event->window, event->hardware_keycode),
               handled ? "handled" : "passed");
      fflush (log);
    }
  return handled;
}

/* ---- everything else is forwarded to the simple context ---- */

static void
keysync_set_client_window (GtkIMContext *context, GdkWindow *window)
{
  gtk_im_context_set_client_window (KEYSYNC_CONTEXT (context)->slave, window);
}

static void
keysync_get_preedit_string (GtkIMContext *context, gchar **str, PangoAttrList **attrs, gint *cursor_pos)
{
  gtk_im_context_get_preedit_string (KEYSYNC_CONTEXT (context)->slave, str, attrs, cursor_pos);
}

static void
keysync_focus_in (GtkIMContext *context)
{
  gtk_im_context_focus_in (KEYSYNC_CONTEXT (context)->slave);
}

static void
keysync_focus_out (GtkIMContext *context)
{
  if (KEYSYNC_CONTEXT (context)->wait_kc == 0)
    flush_pending (KEYSYNC_CONTEXT (context));   /* 交给原来有焦点的输入框（正在等临时键抬起时交给抬起事件安排） */
  gtk_im_context_focus_out (KEYSYNC_CONTEXT (context)->slave);
}

static void
keysync_reset (GtkIMContext *context)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (context);
  /* Chrome 把临时键码当成 Meta 键按下时会顺手重置输入法；这时不能立即提交（会被扔掉）。
   * 正在等某个临时键抬起时，交给抬起事件去安排；否则安排到空闲时刻提交。 */
  if (self->pending->len > 0 && self->wait_kc == 0)
    schedule_flush (self);
  gtk_im_context_reset (self->slave);
}

static void
keysync_set_cursor_location (GtkIMContext *context, GdkRectangle *area)
{
  gtk_im_context_set_cursor_location (KEYSYNC_CONTEXT (context)->slave, area);
}

static void
keysync_set_use_preedit (GtkIMContext *context, gboolean use_preedit)
{
  gtk_im_context_set_use_preedit (KEYSYNC_CONTEXT (context)->slave, use_preedit);
}

static void
keysync_set_surrounding (GtkIMContext *context, const gchar *text, gint len, gint cursor_index)
{
  gtk_im_context_set_surrounding (KEYSYNC_CONTEXT (context)->slave, text, len, cursor_index);
}

static void
on_commit (GtkIMContext *slave, const gchar *str, GtkIMContext *self)
{
  g_signal_emit_by_name (self, "commit", str);
}

static void
on_preedit_changed (GtkIMContext *slave, GtkIMContext *self)
{
  g_signal_emit_by_name (self, "preedit-changed");
}

static void
on_preedit_start (GtkIMContext *slave, GtkIMContext *self)
{
  g_signal_emit_by_name (self, "preedit-start");
}

static void
on_preedit_end (GtkIMContext *slave, GtkIMContext *self)
{
  g_signal_emit_by_name (self, "preedit-end");
}

static gboolean
on_retrieve_surrounding (GtkIMContext *slave, GtkIMContext *self)
{
  gboolean handled = FALSE;
  g_signal_emit_by_name (self, "retrieve-surrounding", &handled);
  return handled;
}

static gboolean
on_delete_surrounding (GtkIMContext *slave, gint offset, gint n_chars, GtkIMContext *self)
{
  gboolean handled = FALSE;
  g_signal_emit_by_name (self, "delete-surrounding", offset, n_chars, &handled);
  return handled;
}

static void
keysync_context_init (KeysyncContext *self)
{
  self->pending = g_string_new (NULL);
  self->flush_id = 0;
  self->fallback_id = 0;
  self->wait_kc = 0;
  self->slave = gtk_im_context_simple_new ();
  g_signal_connect (self->slave, "commit", G_CALLBACK (on_commit), self);
  g_signal_connect (self->slave, "preedit-changed", G_CALLBACK (on_preedit_changed), self);
  g_signal_connect (self->slave, "preedit-start", G_CALLBACK (on_preedit_start), self);
  g_signal_connect (self->slave, "preedit-end", G_CALLBACK (on_preedit_end), self);
  g_signal_connect (self->slave, "retrieve-surrounding", G_CALLBACK (on_retrieve_surrounding), self);
  g_signal_connect (self->slave, "delete-surrounding", G_CALLBACK (on_delete_surrounding), self);
}

static void
keysync_finalize (GObject *object)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (object);
  g_signal_handlers_disconnect_by_data (self->slave, self);
  g_object_unref (self->slave);
  g_string_free (self->pending, TRUE);
  parent_class->finalize (object);
}

static void
keysync_context_class_init (KeysyncContextClass *klass)
{
  GtkIMContextClass *im = GTK_IM_CONTEXT_CLASS (klass);
  GObjectClass *gobject = G_OBJECT_CLASS (klass);

  parent_class = g_type_class_peek_parent (klass);
  gobject->finalize = keysync_finalize;
  im->filter_keypress = keysync_filter_keypress;
  im->set_client_window = keysync_set_client_window;
  im->get_preedit_string = keysync_get_preedit_string;
  im->focus_in = keysync_focus_in;
  im->focus_out = keysync_focus_out;
  im->reset = keysync_reset;
  im->set_cursor_location = keysync_set_cursor_location;
  im->set_use_preedit = keysync_set_use_preedit;
  im->set_surrounding = keysync_set_surrounding;
}

/* ---- GTK IM module entry points ---- */

static const GtkIMContextInfo keysync_info = {
  KEYSYNC_ID,                       /* context id */
  "Keysync (remote desktop)",       /* human readable name */
  "",                               /* translation domain */
  "",                               /* dir for bindtextdomain */
  "",                               /* default for no locale: only when chosen by GTK_IM_MODULE */
};

static const GtkIMContextInfo *info_list[] = { &keysync_info };

G_MODULE_EXPORT void
im_module_init (GTypeModule *module)
{
  const GTypeInfo info = {
    sizeof (KeysyncContextClass),
    NULL, NULL,
    (GClassInitFunc) keysync_context_class_init,
    NULL, NULL,
    sizeof (KeysyncContext),
    0,
    (GInstanceInitFunc) keysync_context_init,
    NULL
  };
  keysync_context_type = g_type_module_register_type (module, GTK_TYPE_IM_CONTEXT, "KeysyncContext", &info, 0);
}

G_MODULE_EXPORT void
im_module_exit (void)
{
}

G_MODULE_EXPORT void
im_module_list (const GtkIMContextInfo ***contexts, int *n_contexts)
{
  *contexts = info_list;
  *n_contexts = G_N_ELEMENTS (info_list);
}

G_MODULE_EXPORT GtkIMContext *
im_module_create (const gchar *context_id)
{
  if (strcmp (context_id, KEYSYNC_ID) == 0)
    return GTK_IM_CONTEXT (g_object_new (keysync_context_type, NULL));
  return NULL;
}
