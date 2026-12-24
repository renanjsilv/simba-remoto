# Ponto de entrada do executável do Windows.
import sys
from simba_remoto.app_tk import main

if __name__ == "__main__":
    alvo = None
    for a in sys.argv[1:]:
        digitos = "".join(c for c in a if c.isdigit())
        if len(digitos) == 9:
            alvo = digitos
            break
    main(codigo_alvo=alvo, segundo_plano="--segundo-plano" in sys.argv[1:])
