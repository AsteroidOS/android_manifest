#!/bin/bash
exec "$(dirname "$(realpath "$0")")/build-p-armv7-binder32.sh" hybris-p-armv7-binder64 "$@"
