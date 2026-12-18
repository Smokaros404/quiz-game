#!/bin/bash -e
# Always start from a fresh copy of stage2's finished system, so that a
# resumed build (./build.sh --resume) reruns this whole stage on a clean tree.
rm -rf "${ROOTFS_DIR}"
copy_previous
