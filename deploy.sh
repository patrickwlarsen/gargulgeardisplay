#!/bin/bash
SRC="$(dirname "$0")/GargulGearDisplay"
DEST="/c/Games/World of Warcraft/_anniversary_/Interface/AddOns/GargulGearDisplay"

rm -rf "$DEST"
cp -r "$SRC" "$DEST"
echo "Deployed GargulGearDisplay to $DEST"
