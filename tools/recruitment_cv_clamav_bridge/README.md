# Optional recruitment CV scanning (self-hosted ClamAV)

This is an opt-in, no-paid-provider path. Until the QA owner configures a
self-hosted scanner endpoint, applicants' PDFs remain private and are labeled
`quarantined_unscanned`. The app does not send those files anywhere. A CV is
sent only after an authenticated owner explicitly chooses **Scan with
self-hosted ClamAV** in the recruitment screen.

## Scanner bridge

Install ClamAV from the operating system's package manager and keep its official
signature database current with the package's `freshclam` updater. The bridge
binds to loopback only, keeps file bytes in memory, streams them to `clamscan`
through stdin, never writes applicant data to logs or temporary files, and
accepts only a 2 MiB PDF with a matching SHA-256. It fails closed when the
ClamAV version output is missing/unparseable or signatures are older than seven
days. It does not delete or move files, and it returns only clean/infected plus
engine/signature versions (never a detected signature name).

Generate a random token with at least 32 characters and run the bridge with
minimal permissions:

```sh
RECRUITMENT_CV_SCANNER_TOKEN="$(openssl rand -hex 32)" \
  deno run --allow-net=127.0.0.1:8787 \
  --allow-env=RECRUITMENT_CV_SCANNER_TOKEN,PATH \
  --allow-run=clamscan \
  tools/recruitment_cv_clamav_bridge/main.ts
```

Place an organization-controlled TLS reverse proxy in front of
`127.0.0.1:8787`, with authentication forwarded unchanged and `/v1/scan` as the
only published path. Do not expose ClamAV's native port directly to the
internet. Use a DNS hostname with a valid HTTPS certificate.

## Server deployment templates (Debian/Ubuntu with systemd + Nginx)

`deploy/sabiha-cv-scanner.service` and
`deploy/nginx-sabiha-cv-scan.conf.example` are ready-to-adapt, unpaid
self-hosted templates. They are not installed or enabled on any server. Use
only an organization-controlled existing host and HTTPS hostname; do not buy
or enable another service for this path.

1. Install the OS ClamAV packages (`clamav`, `clamav-freshclam`) and Deno from
   the administrator-approved official source. Create a dedicated
   `sabiha-cvscan` service user and install this bridge in the root-owned,
   read-only `/opt/sabiha-cv-scanner` directory. Confirm the `clamav` group
   can read the signature database and that `/usr/bin/clamscan` and
   `/usr/local/bin/deno` match the service template; adjust those distro paths
   before enabling it.
2. Enable the signed database updater (`clamav-freshclam`). Create
   `/etc/sabiha-cv-scanner.env` owned by `root:sabiha-cvscan`, mode `0640`,
   containing only `RECRUITMENT_CV_SCANNER_TOKEN=<random 64-hex token>`. Never
   put the token in a command argument, unit file, source control or logs.
3. Install and inspect the systemd unit before enabling it. It runs as the
   dedicated user with no privilege escalation, a read-only system view, a
   private temporary directory, loopback-only Deno network permission, and
   permission to execute only `clamscan`. Verify the bridge listens only on
   `127.0.0.1:8787`; the native ClamAV daemon port must remain private.
4. Include the Nginx example only inside the existing TLS virtual host for the
   approved QA scanner DNS name. Keep only the exact `POST /v1/scan` path,
   preserve bearer and digest headers, enforce the 2 MiB limit, disable request
   buffering/access logging for this path, and proxy to loopback. Do not expose
   port 8787 or ClamAV's native port publicly. Obtain a valid HTTPS certificate
   through the host's existing approved certificate setup. Run
   `systemd-analyze verify` and `nginx -t` on that target before enabling either
   service; these OS-specific templates were not installed or executed on the
   macOS development workstation.
5. Only after a synthetic HTTPS probe succeeds, set the three QA Edge secrets
   below and run the authenticated owner acceptance with synthetic clean and
   EICAR test PDFs. Remove the token and disable the QA route if endpoint,
   signature freshness, or authentication checks fail.

The systemd and Nginx templates are configuration examples, not claims of
server installation. A real hosted scan still needs an owner-approved host,
certificate, hostname and QA secret configuration.

## QA-only Edge secrets

Only after the owner selects an endpoint they control, set these three secrets
on the isolated QA project (never commit values):

- `RECRUITMENT_CV_SCANNER_URL`: exact `https://<host>/v1/scan` URL.
- `RECRUITMENT_CV_SCANNER_HOST`: exact lowercase DNS hostname, pinned by the
  Edge handler. IP literals, redirects, URL credentials, other paths, query
  strings, non-HTTPS URLs, localhost and local/internal suffixes are rejected.
- `RECRUITMENT_CV_SCANNER_TOKEN`: same random bearer token as the bridge.

The Edge handler verifies the authenticated owner and private object path,
re-reads the stored object, checks its size/digest/PDF framing, sends it to the
pinned HTTPS scanner, validates the signed-in owner and scanner result, and
records an append-only result. Missing configuration, stale signatures,
timeouts, malformed results, digest mismatches or database failures do not
mark a file clean. Infected status blocks download. Unscanned downloads retain
the existing explicit warning; no preview or automatic PDF processing is
added.

Local Docker acceptance (2026-12-01) used the official `clamav/clamav:stable`
image digest `sha256:cc5dfc094ba3afcec914ce00a860e9263d24ac6625131fc69c943cdd2bae5f56`,
reported ClamAV **1.5.5** with signature database **28196**, and did not
publish a port or give the scanner network access. A clean synthetic PDF was
reported clean; a valid synthetic PDF with an EICAR test attachment was
reported infected; and a digest mismatch was rejected. The Deno bridge tests
also passed against that local scanner process. This proves local engine and
bridge behavior only; it does not configure or exercise the hosted QA Edge
function.

### Local integrated acceptance (2026-12-03)

`local_docker_main.ts` and `edge_integration.ts` exercise the actual
`recruitment-cv` Edge handler against loopback Supabase Auth, PostgREST, private
Storage, and a ClamAV daemon in a pinned official Docker image. The scanner
container runs with `--network none`, no published ports, and no mounted host
paths. The test sends clean and embedded-EICAR PDF fixtures through the
upload/quarantine/scan RPC path, verifies the recorded scan receipt, allows the
clean download, and confirms the infected download is blocked. It creates only
synthetic local Auth/job/applicant records and turns the generated job off;
records are retained for audit.

For an isolated local drill, start the pinned container and its scanner daemon:

```sh
docker run -d --name sabiha-clamav-qa --network none --entrypoint /bin/sh \
  clamav/clamav@sha256:cc5dfc094ba3afcec914ce00a860e9263d24ac6625131fc69c943cdd2bae5f56 \
  -c 'while :; do sleep 3600; done'
docker exec sabiha-clamav-qa clamd --config-file=/etc/clamav/clamd.conf --foreground=no
```

Run `local_docker_main.ts` with Deno loopback-only network permission, then
`edge_integration.ts` with read access only to local status and synthetic
account files. The harness pins its scanner URL to a reserved test host and
routes only that request to `127.0.0.1`; Auth, Database, Edge handler, and
Storage calls use the actual local Supabase services. This validates the system
flow locally without creating a fake TLS endpoint. It does **not** validate a
hosted HTTPS route or configure the hosted QA project.

No organization-controlled TLS scanner endpoint is configured. Hosted QA
acceptance still requires the owner to provide/approve an HTTPS endpoint,
configure the three QA secrets, and use a synthetic clean/infected pair before
enabling this path for real applicants. Do not upload a real applicant CV for
acceptance. The scanner remains opt-in and fail-closed.
