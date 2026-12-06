# Sabiha Hub local print bridge (QA)

The browser cannot silently choose a macOS printer. This optional loopback
companion submits the server-authorized PDF print job to the configured CUPS
queue. It is not started or installed by the app, and no paper is printed by
the repository tests.

On the current QA Mac, the bridge is installed as the user LaunchAgent
`com.sabiha.hub.qa-print-bridge` with `RunAtLoad` and `KeepAlive`; it listens on
`127.0.0.1:49321`. The application does not install or elevate this helper.

1. Confirm the QA cashier origins (`http://127.0.0.1:8768` and
   `http://127.0.0.1:8769`) and the installed queue (`Star_TSP100III`) in
   macOS Printer settings. The local bridge persists the selected printer,
   roll size and automatic-print switch so this choice survives reloads, PIN
   changes and switching between the two QA ports.
2. Initialize a local configuration. The generated secret is shown once and
   the file is created with owner-only permissions:

   ```sh
   python3 tools/local_print_bridge/server.py \
     --init-origin http://127.0.0.1:8769 \
     --printer-id Star_TSP100III --queue Star_TSP100III
   ```

3. Start it only when you are ready to review direct printing:

   ```sh
   python3 tools/local_print_bridge/server.py
   ```

4. In the cashier's **Printing on this device** settings, select the approved
   profile/roll, set the service to `http://127.0.0.1:49321`, enter the pairing
   secret, and save once per branch on this computer. Both QA cashier ports
   (`8768` and `8769`) read the same local device settings.
   Browser and macOS print-dialog fallback is intentionally disabled; if the
   bridge is unavailable, the print action reports the failure without opening
   another window.
5. Enable the driver's `PageCutType=1` only if that printer profile exposes
   the option. The Star TSP100III QA queue inspected for this task does expose
   partial page cut. CUPS `scaling=100` is fixed by this local configuration;
   verify the paper/driver choice before the approved physical test.

Security: the service binds only to `127.0.0.1`, accepts exact configured
origins and a bearer secret, allows only configured CUPS queue IDs and paper
sizes, caps PDFs at 10 MB, invokes `lp` with an argument list (never a shell),
and persists claim IDs in SQLite. A repeated confirmed job is acknowledged
without re-spooling; an uncertain job is held for inspection and never retried.
Do not add a production origin to this QA service.

Actual printer testing remains a manual acceptance step. The app/server print
claim must be checked before retrying an uncertain result. Preview, PDF export,
and reprint remain independent controls.
