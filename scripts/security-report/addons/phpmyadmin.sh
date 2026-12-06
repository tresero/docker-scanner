# security-report add-on: phpMyAdmin installed from the release archive.
# Compares the installed version with the newest in its branch from phpmyadmin.net's
# version.json. Config: PHPMYADMIN_DIR, the install folder (holds libraries/classes/Version.php).
hostapp_phpmyadmin() {
    local dir=${PHPMYADMIN_DIR:-} cur new="" br
    if [ -z "$dir" ]; then ERRORS+=("phpMyAdmin add-on: set PHPMYADMIN_DIR in the config"); return 0; fi
    cur=$(grep -oP "VERSION = '\K[0-9.]+" "$dir"/libraries/classes/Version.php 2>/dev/null)
    br=${cur%.*}
    if [ -n "$cur" ] && fetch "https://www.phpmyadmin.net/home_page/version.json" "$TMP/pma.json"; then
        new=$(jq -r --arg b "$br" '.releases[].version | select(startswith($b + "."))' "$TMP/pma.json" 2>/dev/null | sort -V | tail -1)
    fi
    hostapp_row phpMyAdmin "$cur" "$new" no "branch $br (phpmyadmin.net/security lists the fixes)"
}
register_hostapp hostapp_phpmyadmin
