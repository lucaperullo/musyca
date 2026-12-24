#!/bin/bash
# Lists the files of a release and signs the list, so that Musyca on Windows and Linux takes updates only from
# its maker: KEYSTORE=musyca-release.p12 ./sign.sh <folder> <version>
# The key is the one of the Android app. Its password lies beside it, in <keystore>.password.
set -euo pipefail
folder="$1"; version="$2"; key="$KEYSTORE"
cd "$folder"
rm -f SHA256SUMS SHA256SUMS.sig
shasum -a 256 Musyca-* > SHA256SUMS
# The version is signed as well, so that nobody can hand out an old release as a new one.
{ printf '%s\n' "$version"; cat SHA256SUMS; } | openssl dgst -sha256 -sign <(openssl pkcs12 -in "$key" -passin "file:$key.password" -nocerts -nodes 2>/dev/null | openssl pkey) -out SHA256SUMS.sig
cat SHA256SUMS
