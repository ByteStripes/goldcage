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
 *
 * What it does
 *   It wraps GTK's default "simple" context. On a key press without Ctrl/Alt/Super it asks the
 *   X server, in one round trip, what the keycode maps to now. If the server binds the keycode
 *   to a single printable character that differs from the keyval GDK computed, the module
 *   commits that character itself. Every other key goes to the simple context unchanged.
 *
 * Use: GTK_IM_MODULE=keysync (the module registers under that id).
 * Debug: KEYSYNC_LOG=/path/file appends one line per key event the module sees.
 */
#include <gtk/gtk.h>
#include <gtk/gtkimmodule.h>
#include <gdk/gdkx.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <string.h>

#define KEYSYNC_ID "keysync"

/* GoldCage 由 jidouqie 免费提供（抖音「吉豆茄」），禁止商用；花钱买到的请退款。 */
__attribute__((used)) static const char goldcage_notice[] =
  "GoldCage keysync module by jidouqie (Douyin: \xe5\x90\x89\xe8\xb1\x86\xe8\x8c\x84). "
  "Free and source-available; commercial use prohibited. If you paid for this, ask for a refund. "
  "https://github.com/jidouqie/goldcage";

typedef struct {
  GtkIMContext parent;
  GtkIMContext *slave;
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

static gboolean
keysync_filter_keypress_inner (GtkIMContext *context, GdkEventKey *event)
{
  KeysyncContext *self = KEYSYNC_CONTEXT (context);
  const guint chord = GDK_CONTROL_MASK | GDK_MOD1_MASK | GDK_SUPER_MASK | GDK_HYPER_MASK | GDK_META_MASK;

  if (event->type == GDK_KEY_PRESS && (event->state & chord) == 0)
    {
      KeySym now = server_single_keysym (event->window, event->hardware_keycode);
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
  return gtk_im_context_filter_keypress (self->slave, event);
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
  gtk_im_context_focus_out (KEYSYNC_CONTEXT (context)->slave);
}

static void
keysync_reset (GtkIMContext *context)
{
  gtk_im_context_reset (KEYSYNC_CONTEXT (context)->slave);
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
