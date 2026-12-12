# security-report

A daily security email for one Ubuntu server. It starts with a **WHAT TO DO** list, with commands, and then covers:

- **Updates:** pending apt updates, security ones first. It also checks that this host's `noble-security` and `noble-updates` lists aren't behind `archive.ubuntu.com`, because a stalled mirror still looks like a clean `apt update`.
- **Security notices:** new Ubuntu Security Notices (USNs) for installed packages, and older ones that are still not installed. Each notice says remote or local: remote if any of its CVEs can be exploited over the network, local if all need someone already on the machine (from the CVSS data on Ubuntu's CVE pages; with none yet, it counts as remote). A package behind a local-only notice shows grey LOCAL ONLY and stays out of the subject line; the next apt upgrade installs it anyway.
- **CVE watchlist:** each CVE in `cve-watchlist`, checked against Ubuntu's CVE feed and the installed version. FIX INSTALLED means Ubuntu names a fixed version (status `pending`, no USN yet) and that version is installed. Each CVE's heading also says remote or local; watched CVEs are reported either way.
- **Kernel:** the running kernel compared with the newest installed one (is a reboot needed?), and Livepatch status.
- **Docker images:** a table from docker-scanner with Status, App, Container (running, exited with its code, not created), Image, Running (the version) and Set tag to, sorted by compose folder. In the HTML email, each row's notes sit on a full-width line under it so the table fits the page. Images with nothing to report are listed under the table, and it says when they are all running. Each security issue is listed once: on its service, or on a row of its own for an issue about the whole compose file, such as a missing `.env`.
- **Docker image CVEs** (with the `docker-cves.sh` add-on): CVEs with a fix in the images of running containers, what fixes each image, and whether to act now or wait. See **Docker image CVEs** under **Add-ons**.
- **Host apps:** apps installed from upstream releases, which apt never updates, compared with the newest release. Each app is checked by an add-on (see **Add-ons**); without any, the section is left out.
- **Logins refused:** 401 responses in the last 24 hours on the sites in `AUTH_SITES`, read from Caddy's JSON access log in `CADDY_LOG_DIR`, per `client_ip`. Split into wrong passwords (a password was sent) and no password (the normal prompt, or a scanner trying paths). An IP with `LOGIN_FAIL_WARN` or more wrong passwords that never logged in shows WORTH A LOOK, and WHAT TO DO adds `LOGIN_BLOCK_HINT` if set. Left out unless `AUTH_SITES` and `CADDY_LOG_DIR` are both set.

When the script hit errors (a failed fetch, a failed docker-scanner run), the Errors section ends with one line on running it again: `systemctl start security-report.service`.

The subject line starts with ATTENTION, WORTH A LOOK or ALL CLEAR. The email has a plain-text part and an HTML part.

It isn't in cron. `security-report.timer` runs it every day at 06:00 America/Denver. With `Persistent=true`, a run missed while the server was off happens at the next boot.

## Files

| Path | What it is |
|---|---|
| `/usr/local/sbin/security-report` | The script (bash) |
| `/etc/security-report/config` | Settings (shell variables, see below) |
| `/etc/security-report/cve-watchlist` | One CVE ID per line. Text after the ID is a note shown in the report. |
| `/etc/security-report/addons.d/` | Add-ons: this server's own checks (see **Add-ons**) |
| `/etc/systemd/system/security-report.service` | Oneshot unit that runs the script |
| `/etc/systemd/system/security-report.timer` | The daily schedule |
| `/var/lib/security-report/` | State: USNs already seen, still-open USNs, the last update list, the watchlist status and each CVE's attack vector once known (`cve-av`). Changes are reported against this state. |

## Manual runs

```
security-report            # build the report, mail it, save state (what the timer does)
security-report --stdout   # print the text version; mails nothing, saves no state
security-report --html     # print the HTML version; mails nothing, saves no state
systemctl start security-report.service   # a real run, the same as the timer's
```

Run it as root. Every mode runs `apt-get update` first.

## Customizing

Nothing in the script needs editing. Settings go in `/etc/security-report/config`, a shell file the script reads (all variables are under **Settings**, and each add-on's under **Add-ons**). CVEs to watch go in `cve-watchlist`. Checks of your own go in add-ons. After a change, run `security-report --stdout` and read the result.

| To | How |
|---|---|
| Change who gets the email | `MAILTO`, `MAILFROM` |
| Change when it runs | `OnCalendar=` in `/etc/systemd/system/security-report.timer`, then `systemctl daemon-reload` |
| Follow a CVE that has no notice yet | Add its ID to `cve-watchlist`, with a note after it |
| Report refused logins on password-protected sites | `AUTH_SITES` and `CADDY_LOG_DIR`; `LOGIN_FAIL_WARN` sets how many wrong passwords count, `LOGIN_BLOCK_HINT` what WHAT TO DO says about them |
| Leave out the Docker images table | `DOCKER_SCANNER_ENV=` |
| Change how long a new image must be out before it's recommended | `SAFE_DAYS` in docker-scanner's `.env` (default 3 days) |
| Check an app installed from upstream releases | Install its add-on (MediaWiki, Roundcube, phpMyAdmin, CiviCRM, PostgREST) and set its folder |
| Skip a host app release you know is bad | `HOSTAPP_HOLD`, one `app=version\|reason` per line. The row shows DEFERRED with your reason and no action; the next release is reported as usual |
| Point host app updates at your own steps | `HOSTAPP_STEPS` |
| Scan Docker images for CVEs | Install `docker-cves.sh` and Trivy |
| Stop a Docker CVE you've looked into from being reported | `DOCKER_CVE_ACCEPT`, one `image\|CVE\|reason` per line. The row turns yellow, shows your reason, and leaves the subject line |
| Also report HIGH CVEs in Docker images | `DOCKER_CVE_SEVERITY=CRITICAL,HIGH` |
| See Docker CVEs that only a local user could exploit | `DOCKER_CVE_LOCAL=report` |
| Change when a CVE counts as likely to be exploited | `DOCKER_CVE_EPSS` (default `0.1`, a 10% chance in the next 30 days) |
| Tell it where your web server config is, to find public containers | `DOCKER_CVE_PROXY_CONF` |
| Add a check of your own | Write an add-on (see **Writing one** under **Add-ons**) |

A setting with several entries goes in double quotes, one entry per line. For example (the image names, CVEs and reasons are your own):

```
DOCKER_CVE_ACCEPT="mariadb:*|CVE-2025-68121|gosu, used only at container start
myapp:*|CVE-2026-12345|the affected module isn't loaded"
HOSTAPP_HOLD="roundcube=1.7.1|breaks the login page"
```

An image pattern such as `mariadb:*` covers every tag. Once an image no longer has the CVE, its line does nothing. Remove it then, so it can't hide the same CVE in a later image.

## Add-ons

Checks that only some servers need live in add-ons, not in the script. An add-on is a bash file named `*.sh` in the add-ons folder (`ADDONS_DIR`, default `/etc/security-report/addons.d`). They are loaded in name order, so a number prefix (`10-mediawiki.sh`) sets the order of the rows. Without add-ons, the report has only the general sections.

Ready-made add-ons are in `addons/` in the repository. Each is off until you copy it into the add-ons folder, and reads its settings from `config`:

| Add-on | Setting | Checks |
|---|---|---|
| `mediawiki.sh` | `MEDIAWIKI_DIR` | newest tarball in the installed branch on releases.wikimedia.org |
| `roundcube.sh` | `ROUNDCUBE_DIR` | newest GitHub release in the branch; red when the notes of a release newer than the installed one mention security |
| `phpmyadmin.sh` | `PHPMYADMIN_DIR` | newest in the branch from phpmyadmin.net's version.json |
| `civicrm.sh` | `CIVICRM_DIR` | newest stable release on latest.civicrm.org; red when a newer release is flagged security or its message mentions security. `CIVICRM_DIR` is the folder holding `xml/version.xml`, or `core/xml/version.xml` for Standalone. |
| `postgrest.sh` | `POSTGREST_BIN` | the binary's `--version` against the newest GitHub release in its major version (older majors still get releases; a newer major is noted); red when the notes of a newer release in the branch mention security or a CVE |
| `docker-cves.sh` | see **Docker image CVEs** below | CVEs with a fix in the images of running containers, scanned with Trivy, in a section of its own |

To turn one on:
```
install -o root -g root -m 755 -d /etc/security-report/addons.d
install -o root -g root -m 644 addons/civicrm.sh /etc/security-report/addons.d/40-civicrm.sh
echo 'CIVICRM_DIR=/var/www/civicrm' >> /etc/security-report/config
security-report --stdout
```

### Docker image CVEs (`docker-cves.sh`)

It needs [Trivy](https://trivy.dev) and takes about 3 seconds per image. It lists CVEs that have a fixed package, in the images of running containers, at `DOCKER_CVE_SEVERITY`.

- **Remote or local:** from each CVE's CVSS vectors. A CVE is local only when every source says local or physical. Local-only CVEs show grey LOCAL ONLY with no action, unless `DOCKER_CVE_LOCAL=report`.
- **What fixes it:** from docker-scanner's results: an upgrade or a newer build (red SECURITY, with the commands), a rebuild for images built here, or nothing yet (yellow WAITING FOR FIX). The newer image is scanned from the registry to show which CVEs it actually fixes.
- **Exploited:** remote CVEs are checked against [CISA's list of exploited CVEs](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) (KEV) and their [EPSS](https://www.first.org/epss/) score.
- **Public:** a web server config proxies to the container (by its loopback port, container name or compose service), or Docker publishes a port on all interfaces.
- **Not waiting:** a newer image still inside docker-scanner's safe days shows red UPGRADE NOW when it fixes a remote CVE that is on the KEV list or at `DOCKER_CVE_EPSS` or above, and the container is public: the known risk outweighs the wait. With no fixed image yet, such a CVE in a public container turns the row red with advice to limit access. In a container nothing outside reaches, the wait stands.
- **Accepted:** CVEs in `DOCKER_CVE_ACCEPT` show yellow with your reason. Neither accepted nor local-only CVEs are in the subject line.

| Setting | Default | Meaning |
|---|---|---|
| `DOCKER_CVE_SEVERITY` | `CRITICAL` | Trivy severities to report, comma-separated (`CRITICAL,HIGH`) |
| `DOCKER_CVE_SKIP_PKGS` | `linux-libc-dev` | Packages never reported, space-separated (kernel headers, which a container never runs) |
| `DOCKER_CVE_ACCEPT` | empty | CVEs you've decided to live with, one `image\|CVE\|reason` per line; the image may be a pattern such as `mariadb:*` |
| `DOCKER_CVE_LOCAL` | `ignore` | `report` lists local-only CVEs like remote ones |
| `DOCKER_CVE_EPSS` | `0.1` | EPSS score from which a remote CVE counts as likely to be exploited |
| `DOCKER_CVE_PROXY_CONF` | Caddy, nginx, Apache | Web server configs to find public containers in. By default `/etc/caddy/Caddyfile`, the Caddyfile of a running Caddy container, `/etc/nginx/sites-enabled/*` and `/etc/apache2/sites-enabled/*` |
| `TRIVY_CACHE_DIR` | Trivy's own | Trivy's database and cache folder |

Add-ons run as root. The folder and each file must be owned by root and not writable by group or others (a symlink's target is checked); anything else is skipped and listed under Errors. Copy add-ons rather than linking to a checkout that other users can write to.

**Writing one.** `addons/example.sh.example` shows both kinds. An add-on can call:

- `register_hostapp FUNC`: FUNC checks one app and ends with `hostapp_row APP INSTALLED NEWEST SECURITY(yes/no) NOTES`. All such checks share the Host apps table, which also handles `HOSTAPP_HOLD`, `HOSTAPP_STEPS` and the WHAT TO DO lines.
- `register_section FUNC`: FUNC prints a section of its own with `section`, `table_start`, `row`, `table_end` and `para`. A row's color follows its status label (OK green, WORTH A LOOK yellow, ERROR red; `kind_of` in the script lists them all).
- `report_bad TEXT`, `report_warn TEXT`: add TEXT to the summary and the subject line.
- `fetch URL FILE`, `add_action KIND TEXT [COMMAND]`, `ERRORS+=("text")`, and `$TMP` for scratch files.

A check that fails (returns non-zero) is listed under Errors and the report goes on. An add-on must not call `exit`, and with `set -u` in effect it must not read unset variables (use `${VAR:-}`). Put its settings in `config`, with empty defaults in the add-on. Test with `security-report --stdout`.

## Settings (`config`)

| Variable | Default | Meaning |
|---|---|---|
| `MAILTO` | `root` | Recipient |
| `MAILFROM` | `root` | Sender. |
| `WATCHLIST` | `/etc/security-report/cve-watchlist` | CVE watchlist file |
| `STATE` | `/var/lib/security-report` | State directory |
| `DOCKER_SCANNER_ENV` | `/root/docker-scanner/.env` | docker-scanner's settings file. The script reads `SCANNER` (path to the binary), `SCAN_DIR` (folder with the compose apps) and `SAFE_DAYS` (default 3). Set it to empty (`DOCKER_SCANNER_ENV=`) to leave out the Docker section. |
| `MAX_LIST_LAG_HOURS` | `24` | Warn when the local package lists are this many hours behind Ubuntu's |
| `UBUNTU_ARCHIVE` | `http://archive.ubuntu.com/ubuntu` | Where to compare the package lists against |
| `AUTH_SITES` | empty | Password-protected sites for Logins refused, space-separated; `host/path` limits one to a path |
| `CADDY_LOG_DIR` | empty | Folder with Caddy's JSON `access.log` (rotated files are read too) |
| `LOGIN_FAIL_WARN` | `10` | Wrong passwords from one IP in 24 hours before it shows WORTH A LOOK |
| `LOGIN_BLOCK_HINT` | empty | Text added to the WHAT TO DO line for such an IP, such as where to block it |
| `ADDONS_DIR` | `/etc/security-report/addons.d` | Add-ons folder; set it to empty (`ADDONS_DIR=`) to load none. Each add-on's own settings are listed under **Add-ons**. |
| `HOSTAPP_STEPS` | empty | Where WHAT TO DO points for host app update steps |
| `HOSTAPP_HOLD` | empty | Host app releases not to recommend, one `app=version\|reason` per line |

## Install on a new machine

It needs Ubuntu: it reads the release codename from `/etc/os-release` and uses Ubuntu's security API.

1. **Install the dependencies.** You need `jq`, `curl`, and a mail server at `/usr/sbin/sendmail` that can deliver to `MAILTO`. On this server that's Postfix relaying to Amazon SES.
   ```
   apt install jq curl
   ```
   Livepatch is optional. Without it (no Ubuntu Pro), the report says Livepatch isn't running.
2. **Copy the files from this server** (paths in the table above): the script, `config`, `cve-watchlist` and both unit files. Don't copy `/var/lib/security-report/`; the first run creates it.
   ```
   install -m 755 security-report /usr/local/sbin/security-report
   install -d /etc/security-report
   install -m 644 config cve-watchlist /etc/security-report/
   install -m 644 security-report.service security-report.timer /etc/systemd/system/
   ```
3. **Edit `config`:** set `MAILTO` and `MAILFROM` for the new machine. Add `DOCKER_SCANNER_ENV=` if it has no docker-scanner. If it does, docker-scanner is installed separately (it's in `/root/docker-scanner/` here) and its `.env` must set `SCANNER` and `SCAN_DIR`.
4. **Check the timer's time zone.** `OnCalendar=*-*-* 06:00:00 America/Denver` is in `security-report.timer`; change it there if needed.
5. **Test without mailing:**
   ```
   security-report --stdout
   ```
   Read the whole output. Problems the script hit (a failed fetch, a failed docker-scanner run) are listed in the report.
6. **Turn it on and send one real email:**
   ```
   systemctl daemon-reload
   systemctl enable --now security-report.timer
   systemctl start security-report.service
   systemctl list-timers security-report.timer
   ```
   The first real run lists the last 30 days of security notices that still apply, then saves its state. From the next run on, it reports only what has changed and what is still open.

## Related

- docker-scanner can also send its own Docker report email with `/root/docker-scanner/docker-scanner-report.sh`. That is separate from this report. On this server it isn't scheduled (checked 2026-11-26).
- Server notes are in `/etc/AGENTS.md`, and the change history, with backup paths, is in `/etc/AGENTS-history.md`.
