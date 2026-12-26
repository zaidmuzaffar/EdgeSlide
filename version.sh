#!/bin/bash
# Prints the app version, which is kept in bundle.sh.
cd "$(dirname "$0")" && sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\).*/\1/p' bundle.sh
