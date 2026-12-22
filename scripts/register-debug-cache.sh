#!/usr/bin/env bash
# APT must recognize the php-builder runtime when it resolves Sury extensions.
set -eo pipefail
. ./scripts/packages.sh
series=${1:?}
version=$("/usr/bin/php$series" -n -r 'if (PHP_ZTS) exit(1); echo PHP_VERSION;')
api=$("/usr/bin/php-config$series" --phpapi)
[[ "$version" == "$series".* && "$api" =~ ^[0-9]{8}$ ]]
[[ $("/usr/bin/php$series" -r 'echo ini_get("extension_dir");') == "/usr/lib/php/$api" ]]
"/usr/bin/php$series" -r '
foreach (array("ctype", "pdo", "phar", "sockets", "tokenizer") as $name) {
    if (!extension_loaded($name)) exit(1);
}'

sources_format=deb add_sury_source
apt-get update -o Dir::Etc::sourcelist="/etc/apt/sources.list.d/setup-php-ubuntu-sury-$VERSION_CODENAME.list" \
  -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 -o APT::Update::Error-Mode=any

# Jammy's original php-common conflicts with the older PHP series.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/pkg/DEBIAN"
cat > "$work/pkg/DEBIAN/control" <<CONTROL
Package: setup-php-cache-$series
Version: $version-1
Architecture: $arch
Maintainer: setup-php <noreply@github.com>
Depends: php-common (>= 2:103~)
Provides: php$series-common, phpapi-$api
Description: PHP $version NTS runtime and common modules from the Ubuntu cache
CONTROL
dpkg-deb --build --root-owner-group "$work/pkg" "$work/cache.deb"
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends php-common "$work/cache.deb"
