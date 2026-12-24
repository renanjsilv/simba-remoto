"""Escreve versao.txt (propriedades do .exe) a partir de pc/simba_remoto/versao.py. Mostra a versão."""
import re
from pathlib import Path
aqui = Path(__file__).parent
v = re.search(r'"([\d.]+)"', (aqui / "../pc/simba_remoto/versao.py").read_text())[1]
t = (aqui / "versao.txt").read_text()
t = re.sub(r"(filevers|prodvers)=\([^)]*\)", lambda m: f"{m[1]}=({v.replace('.', ', ')}, 0)", t)
t = re.sub(r"'(FileVersion|ProductVersion)', '[^']*'", lambda m: f"'{m[1]}', '{v}'", t)
(aqui / "versao.txt").write_text(t)
print(v)
