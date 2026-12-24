"""Gera app/lib/protocolo/dicionario.dart a partir do dicionário do PC (precisam ser idênticos)."""
import base64, sys, os
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "pc"))
from simba_remoto.sinal import DICIONARIO
open(os.path.join(os.path.dirname(__file__), "app/lib/protocolo/dicionario.dart"), "w").write(
    "// GERADO por ferramentas-gerar-dicionario.py — não editar.\n"
    "import 'dart:convert';\n\n"
    f"final List<int> dicionario = base64.decode('{base64.b64encode(DICIONARIO).decode()}');\n")
