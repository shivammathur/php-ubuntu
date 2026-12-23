#!/usr/bin/env bash

get() (
  set -o pipefail
  local extract_dir='' file_path link
  if [ "$1" = "-C" ]; then
    extract_dir=$2
    shift 2
  else
    file_path=$1
    shift
  fi

  for link in "$@"; do
    if [ -n "$extract_dir" ]; then
      # Keep the runner's live status and its user/group-specific permission overrides.
      curl -fsSL "$link" | sudo tar -I zstd -b 256 -xf - -C "$extract_dir" \
        --exclude=var/lib/dpkg/status --exclude='var/lib/dpkg/statoverride*' && exit 0
    else
      curl -fsSL "$link" -o "$file_path" && exit 0
    fi
  done
  exit 1
)

install() {
  # Cache workflows remove the URL list to use the local archive in /tmp.
  local links=("file:///tmp/$tar_file")
  links=("https://github.com/shivammathur/php-ubuntu/releases/download/$release_tag/$tar_file" "https://artifacts.php-ubuntu.setup-php.com/$tar_file" "https://artifacts.setup-php.com/php-ubuntu/$tar_file" "https://dl.cloudsmith.io/public/shivammathur/php-ubuntu/raw/files/$tar_file")
  sudo cp /var/lib/dpkg/status /var/lib/dpkg/status-orig || exit 1
  sudo rm -rf /var/lib/apt/lists/*ondrej*
  get -C / "${links[@]}"
}

merge_status() {
  sudo LC_ALL=C.UTF-8 python3 /usr/sbin/merge_status &&
    sudo mv /var/lib/dpkg/status-orig /var/lib/dpkg/status &&
    sudo rm -f /usr/sbin/merge_status
}

fix_service() {
  local unit="php$version-fpm.service" loaded
  # Namespace and other container runners may only have the SysV init script.
  if [ ! -d /run/systemd/system ]; then
    sudo service "php$version-fpm" restart
    return
  fi
  # systemd reads new units from disk on first start. Cached units may have
  # stale settings even when older systemd versions report no reload needed.
  if loaded=$(systemctl list-units --all --no-legend "$unit" 2>/dev/null) &&
    [ -z "$loaded" ] && sudo systemctl start "$unit" 2>/dev/null; then
    return 0
  fi
  # Reinstalling replaces a running FPM socket with the archive's placeholder.
  sudo systemctl daemon-reload 2>/dev/null || true
  sudo systemctl restart "$unit" 2>/dev/null || true
}

fix_list() {
  local ppa_list
  for ppa_list in /etc/apt/sources.list.d/{ondrej-ubuntu-php,setup-php-ubuntu-sury}-"$VERSION_CODENAME"; do
    if [[ -e "$ppa_list.sources" && -e "$ppa_list.list" ]]; then
      [ -e "/etc/apt/sources.list.d/ubuntu.sources" ] && sudo rm "$ppa_list.list" || sudo rm "$ppa_list.sources"
    fi
  done
}

fix_alternatives() {
  to_wait=()
  sudo update-alternatives --force --install /usr/lib/cgi-bin/php php-cgi-bin /usr/lib/cgi-bin/php"$version" "${version/./}" & to_wait+=($!)
  sudo update-alternatives --force --install /usr/sbin/php-fpm php-fpm /usr/sbin/php-fpm"$version" "${version/./}" & to_wait+=($!)
  sudo update-alternatives --force --install /run/php/php-fpm.sock php-fpm.sock /run/php/php"$version"-fpm.sock "${version/./}" & to_wait+=($!)
  for tool in phpize php-config phpdbg php-cgi php phar.phar phar; do
    sudo update-alternatives --force --install /usr/bin/"$tool" "$tool" /usr/bin/"$tool$version" "${version/./}" \
                             --slave /usr/share/man/man1/"$tool".1.gz "$tool".1.gz /usr/share/man/man1/"$tool$version".1.gz &
    to_wait+=($!)
  done
  wait "${to_wait[@]}"
}

fix_redis_linking() {
  echo -e "; priority=25\nextension=redis.so" | sudo tee /etc/php/"$version"/mods-available/redis.ini
  [ "$(find /etc/php/"$version" -name "25-redis.ini" | wc -l)" -gt 0 ] && sudo find /etc/php/"$version" -name "20-redis.ini" -delete || true
}

. /etc/os-release
version=$1
builds=${2:-release}
ts=${3:-nts}
[ "${builds:?}" = "debug" ] && PHP_PKG_SUFFIX=-dbgsym
arch="$(arch)"
ARCH_SUFFIX=''
release_tag=builds
if [[ $arch == aarch64 || $arch == arm64 ]]; then
  ARCH_SUFFIX=_arm64
  # Choose once, before the download. Keep version-locked libraries together
  # on images that already have the extension dependencies.
  libdir=/usr/lib/aarch64-linux-gnu
  if [[ $VERSION_ID == 22.04 ]]; then
    [[ -e $libdir/libodbc.so.2 && -e $libdir/libnetsnmp.so.40 && -e /usr/bin/shtool ]] || ARCH_SUFFIX=_arm64-minimal
  elif [[ ! -e $libdir/libharfbuzz.so.0 || ! -e $libdir/libavahi-client.so.3 || ! -e $libdir/libpangocairo-1.0.so.0 ]]; then
    ARCH_SUFFIX=_arm64-minimal
  fi
  [[ $ARCH_SUFFIX == _arm64-minimal ]] && release_tag="builds-minimal"
fi
tar_file=php_"$version-$ts$PHP_PKG_SUFFIX"+ubuntu"$VERSION_ID$ARCH_SUFFIX".tar.zst
install || exit 1
# Set up FPM while merging the runner's package database.
(
  fix_alternatives
  fix_service
) &
merge_status || { wait; exit 1; }
fix_list
# CI inspects the unmodified package state to trigger rebuilds.
if [[ ${PHP_UBUNTU_SKIP_REPAIR:-false} != true ]] && ! sudo apt-get check \
  -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=- \
  -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= >/dev/null 2>&1; then
  wait
  repair=(sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --fix-broken --no-remove)
  "${repair[@]}" >/dev/null 2>&1 || (sudo apt-get update -qq >/dev/null 2>&1; "${repair[@]}" >/dev/null) || exit 1
  sudo service "php$version-fpm" status >/dev/null 2>&1 || sudo service "php$version-fpm" restart >/dev/null || exit 1
fi
wait
fix_redis_linking
