. /etc/os-release
. ./scripts/extensions.sh
cp /var/lib/dpkg/status /var/lib/dpkg/status-orig
DEBIAN_FRONTEND=noninteractive apt-get install -f

echo "Installing PHP $PHP_VERSION"

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libpcre2-dev libpcre3-dev

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  php$PHP_VERSION \
  php$PHP_VERSION-amqp \
  php$PHP_VERSION-apcu \
  php$PHP_VERSION-bcmath \
  php$PHP_VERSION-bz2 \
  php$PHP_VERSION-cgi \
  php$PHP_VERSION-cli \
  php$PHP_VERSION-common \
  php$PHP_VERSION-curl \
  php$PHP_VERSION-dba \
  php$PHP_VERSION-dev \
  libphp$PHP_VERSION-embed \
  php$PHP_VERSION-enchant \
  php$PHP_VERSION-fpm \
  php$PHP_VERSION-gd \
  php$PHP_VERSION-gmp \
  php$PHP_VERSION-igbinary \
  php$PHP_VERSION-imagick \
  php$PHP_VERSION-imap \
  php$PHP_VERSION-interbase \
  php$PHP_VERSION-intl \
  php$PHP_VERSION-ldap \
  php$PHP_VERSION-mbstring \
  php$PHP_VERSION-memcache \
  php$PHP_VERSION-memcached \
  php$PHP_VERSION-msgpack \
  php$PHP_VERSION-mysql \
  php$PHP_VERSION-odbc \
  php$PHP_VERSION-opcache \
  php$PHP_VERSION-pgsql \
  php$PHP_VERSION-phpdbg \
  php$PHP_VERSION-pspell \
  php$PHP_VERSION-readline \
  php$PHP_VERSION-redis \
  php$PHP_VERSION-snmp \
  php$PHP_VERSION-soap \
  php$PHP_VERSION-sqlite3 \
  php$PHP_VERSION-sybase \
  php$PHP_VERSION-tidy \
  php$PHP_VERSION-xdebug \
  php$PHP_VERSION-xml \
  php$PHP_VERSION-xsl \
  php$PHP_VERSION-yaml \
  php$PHP_VERSION-zip \
  php$PHP_VERSION-zmq || exit 1

# Jammy also ships PHP 8.1. Do not cache Ubuntu's version if Sury was unavailable.
if [[ $(dpkg-query -W -f='${Version}' "php$PHP_VERSION-cli") != *debsuryorg* ]]; then
  echo "Expected PHP $PHP_VERSION from Sury" >&2
  exit 1
fi

if [[ $PHP_VERSION == "5.6" || $PHP_VERSION == "7.0" || $PHP_VERSION == "7.1" ]]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php$PHP_VERSION-mcrypt php$PHP_VERSION-recode
fi

if [[ $PHP_VERSION == "7.2" || $PHP_VERSION == "7.3" ]]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php$PHP_VERSION-recode
fi

if [[ $PHP_VERSION != "8.0" && $PHP_VERSION != "8.1" && $PHP_VERSION != "8.2" ]]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php$PHP_VERSION-xmlrpc php$PHP_VERSION-json
fi

if [[ $PHP_VERSION = "7.0" || $PHP_VERSION = "7.1" ]]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php$PHP_VERSION-sodium
fi

DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libpcre3-dev libsodium-dev libpq-dev unixodbc-dev
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php-pear

tools=(pear pecl php phar phar.phar php-cgi php-config phpize phpdbg)
for tool in "${tools[@]}"; do
  if [ -e "/usr/bin/$tool$PHP_VERSION" ]; then
    sudo update-alternatives --set "$tool" /usr/bin/"$tool$PHP_VERSION"
  fi
done

# These releases have no corresponding Sury packages on Jammy.
for extension in ast ds pcov; do
  case "$PHP_VERSION-$extension" in
    5.6-*|7.0-pcov) continue ;;
    7.[01]-ast) release=ast-1.0.16 ;;
    7.3-ds) release=ds-1.3.0 ;;
    *)
      DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "php$PHP_VERSION-$extension" || exit 1
      continue
      ;;
  esac
  sudo pecl install -f "$release" && enable_pecl_extension "$extension" || exit 1
done

for extension in sqlsrv pdo_sqlsrv; do
  if [[ $PHP_VERSION =~ 7.[0-3] ]]; then
    sudo pecl install -f "$extension"-5.9.0 && enable_pecl_extension "$extension"
  elif [[ $PHP_VERSION =~ 7.4 ]]; then
    sudo pecl install -f "$extension"-5.10.1 && enable_pecl_extension "$extension"
  elif [[ $PHP_VERSION =~ 8.0 ]]; then
    sudo pecl install -f "$extension"-5.11.1 && enable_pecl_extension "$extension"
  elif [[ $PHP_VERSION =~ 8.[1-2] ]]; then
    sudo pecl install -f "$extension" && enable_pecl_extension "$extension"
  fi
done

if [[ $PHP_VERSION =~ 8.[0-2] ]]; then
  sudo pecl install -f memcache && enable_pecl_extension memcache
fi

if [ "$PHP_VERSION" = "5.6" ]; then
  sudo pecl install -f mongo
  enable_pecl_extension mongo
fi

if [[ $PHP_VERSION =~ 7.4|8.0 ]]; then
  sudo pecl install -f mongodb-1.20.1 && enable_pecl_extension mongodb
elif [[ $PHP_VERSION = 8.2 ]]; then
  sudo pecl install -f mongodb && enable_pecl_extension mongodb
else
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends php$PHP_VERSION-mongodb
fi

add_swoole || exit 1
add_oauth packages

DEBIAN_FRONTEND=noninteractive apt-get autoremove -y

sudo rm -rf /var/cache/apt/archives/*.deb || true
sudo rm -rf /var/cache/apt/archives/*.ddeb || true

if [ -d /run/systemd/system ]; then
  sudo systemctl daemon-reload 2>/dev/null || true
  sudo systemctl enable php"$PHP_VERSION"-fpm 2>/dev/null || true
fi

sed -i 's/TIMEOUT=.*/TIMEOUT=5/g' /etc/init.d/php"$PHP_VERSION"-fpm
service php"$PHP_VERSION"-fpm restart >/dev/null 2>&1 || service php"$PHP_VERSION"-fpm restart >/dev/null 2>&1 || service php"$PHP_VERSION"-fpm start >/dev/null 2>&1
service php"$PHP_VERSION"-fpm status
