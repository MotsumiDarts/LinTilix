#!/usr/bin/env sh

if [ -z  "$1" ]; then
    export PREFIX=/usr
    # Make sure only root can run our script
    if [ "$(id -u)" != "0" ]; then
        echo "This script must be run as root" 1>&2
        exit 1
    fi
else
    export PREFIX=$1
fi

echo "Uninstalling from prefix ${PREFIX}"

rm ${PREFIX}/bin/lintilix
rm ${PREFIX}/share/glib-2.0/schemas/vet.buffalo.LinTilix.gschema.xml
glib-compile-schemas ${PREFIX}/share/glib-2.0/schemas/
rm -rf ${PREFIX}/share/lintilix

find ${PREFIX}/share/locale -type f -name "lintilix.mo" -delete
find ${PREFIX}/share/icons/hicolor -type f -name "vet.buffalo.LinTilix.png" -delete
find ${PREFIX}/share/icons/hicolor -type f -name "vet.buffalo.LinTilix*.svg" -delete
rm ${PREFIX}/share/nautilus-python/extensions/open-lintilix.py
rm ${PREFIX}/share/dbus-1/services/vet.buffalo.LinTilix.service
rm ${PREFIX}/share/applications/vet.buffalo.LinTilix.desktop
rm ${PREFIX}/share/metainfo/vet.buffalo.LinTilix.appdata.xml
rm ${PREFIX}/share/man/man1/lintilix.1.gz
rm ${PREFIX}/share/man/*/man1/lintilix.1.gz
