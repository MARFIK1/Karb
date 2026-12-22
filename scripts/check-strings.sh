#!/bin/bash
# Fails when a tr("…") key in the sources has no Polish translation.
cd "$(dirname "$0")/.."
missing=$(comm -23 <(grep -rhoE 'tr\("([^"\\]|\\.)*"' Sources | sed -E 's/^tr\("//; s/"$//' | sort -u) \
                   <(sed -E 's/^"(([^"\\]|\\.)*)" = .*/\1/' Resources/pl.lproj/Localizable.strings | sort -u))
[[ -z "$missing" ]] && echo "All strings are translated." || { echo "$missing"; exit 1; }
