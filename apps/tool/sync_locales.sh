#!/bin/sh
# Übernimmt die Übersetzungen der Web-Oberfläche – App und Web zeigen damit dieselben Texte in denselben Sprachen.
# Nach jeder Änderung an frontend/src/locales ausführen: ./tool/sync_locales.sh
set -e
cd "$(dirname "$0")/.."
rm -f assets/locales/*.json
cp ../frontend/src/locales/*.json assets/locales/
ls assets/locales | wc -l | xargs echo "Sprachen übernommen:"
