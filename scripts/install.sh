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
      # Read 128 KiB records and keep the runner's status live during the merge.
      curl -fsSL "$link" | sudo tar -I zstd -b 256 -xf - -C "$extract_dir" --exclude=var/lib/dpkg/status && exit 0
    else
      curl -fsSL "$link" -o "$file_path" && exit 0
    fi
  done
  exit 1
)

install_missing_prerequisites() {
  # Some ARM64 images omit libraries that the PHP caches expect on the host.
  # Let APT select compatible versions before taking the dpkg snapshot.
  local package status
  local -a packages=(libavahi-client3 libpangocairo-1.0-0) missing=()
  local -A installed=()
  if [[ $VERSION_ID == 22.04 ]]; then
    packages+=(libaspell15 libenchant-2-2 libfbclient2 libodbc2 libqdbm14 librabbitmq4
              libsnmp40 libsybdb5 libtidy5deb1 libzip4 libzmq5)
    # Jammy Sury caches bundle libmemcached and need IMAP, Snappy and shtool.
    if [[ $builds == release && $ts == nts && $version =~ ^(5\.6|7\.[0-4]|8\.[01])(\.|$) ]]; then
      packages+=(libc-client2007e libsnappy1v5 shtool)
    else
      packages+=(libmemcached11)
    fi
  fi

  while read -r package status; do
    [[ $status == installed ]] && installed[$package]=1
  done < <(dpkg-query -W -f='${Package} ${db:Status-Status}\n' "${packages[@]}" 2>/dev/null)
  for package in "${packages[@]}"; do
    [[ ${installed[$package]:-} ]] || missing+=("$package")
  done
  ((${#missing[@]})) || return 0

  local -a apt=(sudo env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 -o DPkg::Lock::Timeout=30)
  local -a args=(install -y --no-install-recommends --no-remove "${missing[@]}")
  "${apt[@]}" "${args[@]}" || { "${apt[@]}" update -qq && "${apt[@]}" "${args[@]}"; }
}

install() {
  # Cache workflows remove the URL list to use the local archive in /tmp.
  local links=("file:///tmp/$tar_file")
  links=("https://github.com/shivammathur/php-ubuntu/releases/download/builds/$tar_file" "https://artifacts.php-ubuntu.setup-php.com/$tar_file" "https://artifacts.setup-php.com/php-ubuntu/$tar_file" "https://dl.cloudsmith.io/public/shivammathur/php-ubuntu/raw/files/$tar_file")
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

fix_packages() {
  # Check installed dependencies without rebuilding the repository package caches.
  # Repairs still use the runner's sources and caches below.
  if ! sudo apt-get check -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=- \
    -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= 2>/dev/null; then
    # Let FPM finish starting before a repair can change its packages.
    wait
    sudo apt --fix-broken install -y || (sudo apt-get update && sudo apt --fix-broken install -y)
  fi
}

fix_list() {
  local ppa_list
  for ppa_list in /etc/apt/sources.list.d/{ondrej-ubuntu-php,setup-php-ubuntu-sury}-"$VERSION_CODENAME"; do
    if [[ -e "$ppa_list.sources" && -e "$ppa_list.list" ]]; then
      [ -e "/etc/apt/sources.list.d/ubuntu.sources" ] && sudo rm "$ppa_list.list" || sudo rm "$ppa_list.sources"
    fi
  done
  if [[ $builds == debug && ! -s /etc/apt/setup-php-sury-mirrors.txt ]]; then
    list="$(grep -lr "ondrej/php" /etc/apt/sources.list.d 2>/dev/null | head -n 1)"
    [ -n "$list" ] && sudo apt-get update -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0"
  fi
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

export DEBIAN_FRONTEND=noninteractive
. /etc/os-release
version=$1
builds=${2:-release}
ts=${3:-nts}
[ "${builds:?}" = "debug" ] && PHP_PKG_SUFFIX=-dbgsym
arch="$(arch)"
[[ "$arch" = "aarch64" || "$arch" = "arm64" ]] && ARCH_SUFFIX='_arm64' || ARCH_SUFFIX=''
tar_file=php_"$version-$ts$PHP_PKG_SUFFIX"+ubuntu"$VERSION_ID$ARCH_SUFFIX".tar.zst
if [[ -n $ARCH_SUFFIX ]]; then
  install_missing_prerequisites || exit 1
fi
install || exit 1
# Set up FPM while merging the package database and checking dependencies.
(
  fix_alternatives
  fix_service
) &
merge_status || { wait; exit 1; }
fix_list
fix_packages
wait
fix_redis_linking
