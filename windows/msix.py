"""Gera o pacote MSIX do Simba Remoto (formato da Microsoft Store) sem ferramentas do Windows.

MSIX = ZIP (OPC) com AppxManifest.xml + AppxBlockMap.xml (SHA-256 de cada bloco de 64 KiB)
+ [Content_Types].xml. Os arquivos vão sem compressão (permitido pela especificação), o que
deixa o mapa de blocos simples.

uso: msix.py [--nome N] [--publisher "CN=..."] [--publisher-nome "..."] [--versao 1.4.0.0] [--saida arq.msix]
  Para a Store, use exatamente o "Package/Identity/Name" e o "Publisher" que o Partner Center
  mostra em "Gerenciamento de produtos > Identidade do produto".
"""
import argparse
import base64
import hashlib
import os
import subprocess
import sys
import zipfile
from xml.sax.saxutils import escape

AQUI = os.path.dirname(os.path.abspath(__file__))
ICONE = "/home/renan/simba-os/pacotes/simba/raiz/usr/share/icons/hicolor/512x512/apps/simba.png"
BLOCO = 65536

MANIFESTO = """<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
         IgnorableNamespaces="uap rescap">
  <Identity Name="{nome}" Publisher="{publisher}" Version="{versao}" ProcessorArchitecture="x64"/>
  <Properties>
    <DisplayName>Simba Remoto</DisplayName>
    <PublisherDisplayName>{publisher_nome}</PublisherDisplayName>
    <Logo>Assets\\StoreLogo.png</Logo>
    <Description>Acesso remoto P2P sem servidor, com criptografia de ponta a ponta.</Description>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0" MaxVersionTested="10.0.26100.0"/>
  </Dependencies>
  <Resources>
    <Resource Language="pt-BR"/>
  </Resources>
  <Applications>
    <Application Id="SimbaRemoto" Executable="SimbaRemoto.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="Simba Remoto" Description="Acesso remoto P2P sem servidor"
          BackgroundColor="transparent" Square150x150Logo="Assets\\Square150x150Logo.png"
          Square44x44Logo="Assets\\Square44x44Logo.png">
        <uap:DefaultTile Wide310x150Logo="Assets\\Wide310x150Logo.png"/>
      </uap:VisualElements>
    </Application>
  </Applications>
  <Capabilities>
    <Capability Name="internetClient"/>
    <Capability Name="internetClientServer"/>
    <Capability Name="privateNetworkClientServer"/>
    <rescap:Capability Name="runFullTrust"/>
  </Capabilities>
</Package>
"""

TIPOS = """<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="exe" ContentType="application/x-msdownload"/>
<Default Extension="png" ContentType="image/png"/>
<Override PartName="/AppxManifest.xml" ContentType="application/vnd.ms-appx.manifest+xml"/>
<Override PartName="/AppxBlockMap.xml" ContentType="application/vnd.ms-appx.blockmap+xml"/>
</Types>"""


def gerar_icones(pasta):
    os.makedirs(pasta, exist_ok=True)
    m = ["magick", ICONE, "-filter", "point"]
    subprocess.run(m + ["-resize", "44x44", f"{pasta}/Square44x44Logo.png"], check=True)
    subprocess.run(m + ["-resize", "150x150", f"{pasta}/Square150x150Logo.png"], check=True)
    subprocess.run(m + ["-resize", "50x50", f"{pasta}/StoreLogo.png"], check=True)
    subprocess.run(["magick", "-size", "310x150", "xc:#2a2c31", "(", ICONE, "-filter", "point", "-resize", "120x120", ")",
                    "-gravity", "center", "-composite", f"{pasta}/Wide310x150Logo.png"], check=True)


def montar(args):
    exe = os.path.join(AQUI, "dist", "SimbaRemoto.exe")
    assets = os.path.join(AQUI, "msix-assets")
    gerar_icones(assets)
    manifesto = MANIFESTO.format(nome=escape(args.nome), publisher=escape(args.publisher, {'"': "&quot;"}),
                                 publisher_nome=escape(args.publisher_nome), versao=args.versao).encode()
    partes = [("SimbaRemoto.exe", open(exe, "rb").read())]
    for f in sorted(os.listdir(assets)):
        partes.append((f"Assets/{f}", open(os.path.join(assets, f), "rb").read()))
    partes.append(("AppxManifest.xml", manifesto))

    blocos = []
    with zipfile.ZipFile(args.saida, "w", zipfile.ZIP_STORED, allowZip64=True) as z:
        for nome, dados in partes:
            info = zipfile.ZipInfo(nome, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_STORED
            z.writestr(info, dados)
            # tamanho do cabeçalho local (30 + nome + extra; extra = ZIP64 quando > 4 GB, não é o caso)
            lfh = 30 + len(nome.encode())
            hashes = "".join(
                f'<Block Hash="{base64.b64encode(hashlib.sha256(dados[i:i + BLOCO]).digest()).decode()}"/>'
                for i in range(0, len(dados), BLOCO))
            blocos.append(f'<File Name="{escape(nome.replace("/", chr(92)))}" Size="{len(dados)}" '
                          f'LfhSize="{lfh}">{hashes}</File>')
        mapa = ('<?xml version="1.0" encoding="UTF-8"?>\n'
                '<BlockMap xmlns="http://schemas.microsoft.com/appx/2010/blockmap" '
                'HashMethod="http://www.w3.org/2001/04/xmlenc#sha256">' + "".join(blocos) + "</BlockMap>")
        for nome, dados in (("AppxBlockMap.xml", mapa.encode()), ("[Content_Types].xml", TIPOS.encode())):
            info = zipfile.ZipInfo(nome, date_time=(2026, 1, 1, 0, 0, 0))
            z.writestr(info, dados)
    print(f"{args.saida}: {os.path.getsize(args.saida) / 1e6:.1f} MB  ({args.nome} / {args.publisher} / {args.versao})")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--nome", default="SimbaOS.SimbaRemoto")
    p.add_argument("--publisher", default="CN=Simba OS, O=Simba OS, C=BR")
    p.add_argument("--publisher-nome", default="Simba OS")
    p.add_argument("--versao", default="1.4.0.0")
    p.add_argument("--saida", default=os.path.join(AQUI, "SimbaRemoto.msix"))
    montar(p.parse_args())
