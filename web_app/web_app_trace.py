"""Start robot_control's web server with tracing that ends up in the journal.

Used by web_app.service through WEB_CMD in web_app.env, in place of
`python -m robot_control.web.web_server`; every argument is passed on
unchanged. It does not touch the robot_control checkout.

- SIGUSR1 prints the Python stack of every thread to stderr (the journal).
  faulthandler does that from C, without the GIL, so it still works when
  the server is frozen because one thread holds the GIL:
      kill -USR1 $(systemctl show -p MainPID --value web_app)
      journalctl -u web_app -n 300
- A crash (SIGSEGV, SIGABRT, ...) prints the stacks too.
- Every runner log line (what the web UI's log shows) also goes to stdout
  as "[runner] ...", so the journal shows the last step before a hang.
"""

import faulthandler
import os
import signal
import sys

# What `python -m` does: robot_control is not installed in the venv, it is
# imported from the checkout, which is the service's WorkingDirectory.
sys.path.insert(0, os.getcwd())

faulthandler.enable(all_threads=True)
faulthandler.register(signal.SIGUSR1, all_threads=True)

from robot_control.web import web_server  # noqa: E402 -- after sys.path

_on_log = getattr(web_server.WebControlServer, "_on_log", None)
if _on_log is None:
    print("[web_app_trace] WebControlServer._on_log not found: runner log stays off the journal", flush=True)
else:

    def _on_log_traced(self, message: str) -> None:
        print(f"[runner] {message}", flush=True)
        _on_log(self, message)

    # Patched before main() builds the server, so runner.log.connect(self._on_log)
    # connects this one.
    web_server.WebControlServer._on_log = _on_log_traced

print(f"[web_app_trace] stack dump: kill -USR1 {os.getpid()}", flush=True)
sys.argv[0] = web_server.__file__
web_server.main()
