#!/usr/bin/env bash

# shellcheck source=/dev/null
. /etc/os-release

if [[ ${NIGHTLY:?} == false && ${TS:?} == nts && ${BUILDS:-release} == release &&
      $VERSION_ID == 22.04 && $PHP_VERSION =~ ^(5\.6|7\.[0-4]|8\.[01])$ ]]; then
  echo packages
else
  echo php-builder
fi
