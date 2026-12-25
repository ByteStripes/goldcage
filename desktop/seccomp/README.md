# Chrome user namespace sandbox

`chrome-userns.json` is derived from the [Moby default seccomp profile](https://github.com/moby/profiles/blob/8c7b0d245fcc96dcb12ded02e1c2a976933cda90/seccomp/default.json) under the Apache 2.0 license. The upstream license accompanies this copy.

The four extra rules match the exact Linux syscall arguments used by Chromium on amd64 and arm64. The browser checks `clone(CLONE_NEWUSER | SIGCHLD)` and `unshare(CLONE_NEWUSER)`, starts the sandboxed zygote with user, PID, and network namespaces, then uses `clone(CLONE_NEWPID | SIGCHLD)` for renderer processes. Linux still checks the caller's capabilities in the relevant user namespace. The original `clone3` behavior, mount restrictions, default action, and capability checks are retained.

To refresh the base rules, update the pinned Moby profile and reapply the four Chromium rules. Verify that Chrome can start, that `chrome://sandbox` reports Namespace for Layer 1 Sandbox and Yes for Seccomp-BPF sandbox, and that the desktop still uses the default Docker capability set.
