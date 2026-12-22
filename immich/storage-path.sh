#!/bin/bash
# Potential aliases on all Unraid pools/disks, including ancestor mounts.
# This is only one part of storage validation; it does not resolve symlinks.
# shellcheck disable=SC2034
watched_path='^(/$|/mnt(/?$|/[^/]+(/?$|/immich-(backup|photo)(/|$))))'
