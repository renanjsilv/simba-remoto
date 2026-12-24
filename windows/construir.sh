#!/bin/sh
# Gera dist/SimbaRemoto.exe (executável único standalone) com o Python do Windows dentro do Wine
# (prefixo em ~/sdk/win/prefixo).
set -e
cd "$(dirname "$0")"
export WINEPREFIX="$HOME/sdk/win/prefixo" WINEDEBUG=-all
python3 versao-gerar.py
rm -rf build dist
wine 'C:\py312\python.exe' -m PyInstaller --noconfirm --clean --onefile --windowed \
  --name SimbaRemoto --icon simba.ico --version-file versao.txt \
  --add-data "simba.png;." --add-data "simba.ico;." \
  --paths ../pc \
  --collect-all aiortc --collect-all av --collect-all aioice --collect-submodules simba_remoto \
  --hidden-import mss --collect-all winrt \
  --exclude-module gi --exclude-module matplotlib --exclude-module IPython \
  SimbaRemoto.py 2>&1 | grep -vE "MESA|pci id" | tail -10

echo "Assinando digitalmente o executável..."
~/sdk/jdk21/bin/java -jar ~/sdk/win/jsign.jar --replace \
  --keystore ~/.local/share/simba-codesign/simba-os-codesign.p12 --storetype PKCS12 \
  --storepass "file:$HOME/.local/share/simba-codesign/senha-p12" \
  --tsaurl http://timestamp.digicert.com --tsmode RFC3161 \
  --name "Simba Remoto" dist/SimbaRemoto.exe

cp dist/SimbaRemoto.exe ../SimbaRemoto.exe
ls -lh dist/SimbaRemoto.exe ../SimbaRemoto.exe
