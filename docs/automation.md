# Automated scanning with email

[`scripts/security-report/`](../scripts/security-report/) holds `security-report`, a daily security email for a whole Ubuntu server: apt updates, Ubuntu security notices, a CVE watchlist, the kernel, refused logins, and docker-scanner for its Docker images. Its [README](../scripts/security-report/README.md) covers what the email contains, how to customize it, its settings and how to install it. `config.example` and `cve-watchlist.example` in the same folder are starting points for `/etc/security-report/config` and `cve-watchlist`. `addons/` holds ready-made add-ons for apps installed from upstream releases (MediaWiki, Roundcube, phpMyAdmin, CiviCRM, PostgREST), a Docker image CVE scan with Trivy, and an example; none is used until it is copied into the server's add-ons folder.

Not on Ubuntu: run docker-scanner from cron with `-format html -output <file>` and mail the file.
