# Resets Tilix settings to default for testing purposes
gsettings list-schemas | grep Tilix | xargs -n 1 gsettings reset-recursively
dconf list /vet/buffalo/LinTilix/profiles/ | xargs -I {} dconf reset -f "/vet/buffalo/LinTilix/profiles/"{}
