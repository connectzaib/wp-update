#!/bin/bash
set -e

trap 'echo ""; echo "Error occurred on line $LINENO"; exit 1' ERR

# Ask for path if not passed as argument
if [ -z "$1" ]; then
    echo "Current directory:"
    echo "  $(pwd)"
    echo ""

    echo "Example path:"
    echo "  /home/example.com/public_html"
    echo ""

    read -rp "Enter WordPress path: " WP_PATH
else
    WP_PATH="$1"
fi

echo ""
echo "========================================"
echo "WordPress Update Utility"
echo "========================================"
echo ""

cd "$WP_PATH" || {
    echo "Failed to change directory"
    exit 1
}

# Verify WordPress installation
if [ ! -f "wp-config.php" ]; then
    echo "wp-config.php not found."
    echo "This does not appear to be a WordPress installation."
    exit 1
fi

# Verify WP CLI exists
if ! command -v wp > /dev/null 2>&1; then
    echo "WP-CLI is not installed."
    exit 1
fi

# Verify WP Core Installed
if ! wp core is-installed --allow-root > /dev/null 2>&1; then
    echo "WordPress core is not installed."
    echo "Invalid WordPress path."
    exit 1
fi

SITE_URL=$(wp option get siteurl --allow-root)
DB_NAME=$(wp config get DB_NAME --allow-root)

DATE=$(date +%d-%m-%Y)
TODAY_BACKUP="$WP_PATH/wp-content/backup/$DATE"
INFO_FILE="$TODAY_BACKUP/info.txt"
DB_FILE="$TODAY_BACKUP/${DB_NAME}.sql"

mkdir -p "$TODAY_BACKUP"

# Lock permissions
chmod 700 "$TODAY_BACKUP"
chmod 700 "$WP_PATH/wp-content/backup" 2>/dev/null || true

echo "Site URL : $SITE_URL"
echo "WP Path  : $WP_PATH"
echo "Database : $DB_NAME"
echo ""

echo "Working Directory: $(pwd)"
echo "Working Directory: $(pwd)" >> "$INFO_FILE"

echo "Backup folder created: $TODAY_BACKUP"

echo "Update Report - $DATE" > "$INFO_FILE"
echo "========================" >> "$INFO_FILE"

echo ""
echo "Checking for updates..."
echo ""

wp transient delete update_core --allow-root || true

echo "Checking WordPress core updates..."
wp core check-update --allow-root || true

echo ""
echo "Checking plugin updates..."
wp plugin list --update=available --allow-root || true

echo ""
echo "Checking theme updates..."
wp theme list --update=available --allow-root || true

echo ""
echo "Saving update information..."

echo "Core Updates:" >> "$INFO_FILE"
wp core check-update --allow-root >> "$INFO_FILE" || true

echo "" >> "$INFO_FILE"
echo "Plugin Updates:" >> "$INFO_FILE"
wp plugin list --update=available --allow-root >> "$INFO_FILE" || true

echo "" >> "$INFO_FILE"
echo "Theme Updates:" >> "$INFO_FILE"
wp theme list --update=available --allow-root >> "$INFO_FILE" || true

echo ""
echo "Backing up database..."
echo "Database backup file:"
echo "  $DB_FILE"

wp db export "$DB_FILE" --allow-root

PLUGINS=$(wp plugin list --update=available --field=name --allow-root)
PLUGIN_COUNT=0

if [ ! -z "$PLUGINS" ]; then
    echo ""
    echo "Backing up plugins..."

    mkdir -p "$TODAY_BACKUP/plugins"
    chmod 700 "$TODAY_BACKUP/plugins"

    for plugin in $PLUGINS; do
        VERSION=$(wp plugin get "$plugin" --field=version --allow-root)

        echo "  Backing up plugin: $plugin ($VERSION)"

        tar -czf \
            "$TODAY_BACKUP/plugins/${plugin}-${VERSION}.tar.gz" \
            "wp-content/plugins/$plugin"

        PLUGIN_COUNT=$((PLUGIN_COUNT + 1))
    done
fi

THEMES=$(wp theme list --update=available --field=name --allow-root)
THEME_COUNT=0

if [ ! -z "$THEMES" ]; then
    echo ""
    echo "Backing up themes..."

    mkdir -p "$TODAY_BACKUP/themes"
    chmod 700 "$TODAY_BACKUP/themes"

    for theme in $THEMES; do
        VERSION=$(wp theme get "$theme" --field=version --allow-root)

        echo "  Backing up theme: $theme ($VERSION)"

        tar -czf \
            "$TODAY_BACKUP/themes/${theme}-${VERSION}.tar.gz" \
            "wp-content/themes/$theme"

        THEME_COUNT=$((THEME_COUNT + 1))
    done
fi

echo ""
echo "========================================"
echo "Backups completed successfully."
echo "========================================"

echo ""
echo "Database Backup:"
echo "  $DB_FILE"

if [ -d "$TODAY_BACKUP/plugins" ]; then
    echo ""
    echo "Plugin Backups:"
    echo "  Path : $TODAY_BACKUP/plugins"
    echo "  Files: $PLUGIN_COUNT tar.gz files"
fi

if [ -d "$TODAY_BACKUP/themes" ]; then
    echo ""
    echo "Theme Backups:"
    echo "  Path : $TODAY_BACKUP/themes"
    echo "  Files: $THEME_COUNT tar.gz files"
fi

echo ""
echo "Please verify backups before continuing."
echo "Check that the above paths and file counts are correct."
echo ""

read -rp "Proceed with updates? (y/n): " CONFIRM

if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
    echo ""
    echo "Update process cancelled by user."
    exit 0
fi

echo ""
echo "========================================"
echo "Starting Updates"
echo "========================================"
echo ""

echo "Updating WordPress core..."
wp core update --allow-root

echo ""
echo "Updating WordPress database..."
wp core update-db --allow-root

echo ""
echo "Updating plugins..."
wp plugin update --all --allow-root

echo ""
echo "Updating themes..."
wp theme update --all --allow-root

echo ""
echo "Updating translations/languages..."
wp language core update --allow-root || true
wp language plugin update --all --allow-root || true
wp language theme update --all --allow-root || true

# Core updates on multisite network
if wp core is-installed --network > /dev/null 2>&1; then
    echo ""
    echo "Updating multisite network database..."
    wp core update-db --network --allow-root
fi

# Handle WooCommerce database updates if installed
if wp plugin is-installed woocommerce --allow-root > /dev/null 2>&1; then
    echo ""
    echo "Running WooCommerce database updates..."
    wp wc update --allow-root
fi

# Handle WooCommerce database updates on multisite if installed
if wp plugin is-installed woocommerce --allow-root > /dev/null 2>&1 && \
   wp core is-installed --network > /dev/null 2>&1; then

    echo ""
    echo "Running WooCommerce multisite updates..."

    for site_id in $(wp site list --field=blog_id --allow-root); do
        site_url=$(wp site list --field=url --blog_id=${site_id} --allow-root)

        if wp plugin is-active woocommerce --url="$site_url" --allow-root > /dev/null 2>&1; then
            echo "  Updating WooCommerce DB for: $site_url"

            wp wc update --url="$site_url" --allow-root
        fi
    done
fi

# Handle Elementor database updates if installed
if wp plugin is-installed elementor --allow-root > /dev/null 2>&1; then
    echo ""
    echo "Running Elementor database updates..."

    wp elementor update db --allow-root

    # Handle Elementor database updates on multisite
    if wp core is-installed --network > /dev/null 2>&1; then
        wp elementor update db --network --allow-root
    fi
fi

# Handle Elementor Pro database updates if installed
if wp plugin is-installed elementor-pro --allow-root > /dev/null 2>&1; then
    echo ""
    echo "Running Elementor Pro database updates..."

    wp elementor-pro update db --allow-root

    # Handle Elementor Pro database updates on multisite
    if wp core is-installed --network > /dev/null 2>&1; then
        wp elementor-pro update db --network --allow-root
    fi
fi

# Handle Redirection database updates if installed
if wp plugin is-installed redirection --allow-root > /dev/null 2>&1; then
    echo ""
    echo "Running Redirection database updates..."

    wp redirection database upgrade --allow-root
fi

echo ""
echo "Clearing caches..."

wp transient delete --all --allow-root || true
wp cache flush --allow-root || true

if wp plugin is-installed litespeed-cache --allow-root > /dev/null 2>&1; then
    echo "Purging LiteSpeed cache..."
    wp litespeed-purge all --allow-root || true
fi

if wp plugin is-installed wp-rocket --allow-root > /dev/null 2>&1; then
    echo "Clearing WP Rocket cache..."
    wp rocket clean --allow-root || true
fi

echo ""
echo "========================================"
echo "Backup and updates completed successfully."
echo "========================================"
echo ""
