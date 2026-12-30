# Simba Remoto para Nintendo Switch.  make = simba-remoto.nro   make linux = a mesma tela no computador, para testar
export DEVKITPRO ?= $(HOME)/sdk/devkitpro
DEVKITA64 := $(DEVKITPRO)/devkitA64
PORTLIBS := $(DEVKITPRO)/portlibs/switch
TOOLS := $(DEVKITPRO)/tools/bin
CC := $(DEVKITA64)/bin/aarch64-none-elf-gcc
MBED ?= $(HOME)/sdk/fontes/mbedtls-2.28.10
VERSAO := $(shell grep -oE '[0-9]+\.[0-9]+\.[0-9]+' ../pc/simba_remoto/versao.py | head -1)
TITULO := 0553494D42410000
ARCH := -march=armv8-a+crc+crypto -mtune=cortex-a57 -mtp=soft -fPIE
FONTES := fonte/main.c fonte/nucleo.c fonte/plataforma.c terceiros/cJSON.c
O := build
OBJ := $(FONTES:%.c=$(O)/%.o)
LIBS := $(shell PKG_CONFIG_LIBDIR=$(PORTLIBS)/lib/pkgconfig pkg-config --static --libs SDL2_ttf sdl2) -lmbedtls -lmbedx509 -lmbedcrypto -lnx -lm

simba-remoto.nro: $(O)/simba-remoto.elf $(O)/simba-remoto.nacp icone.jpg romfs/logo.bmp
	$(TOOLS)/elf2nro $< $@ --icon=icone.jpg --nacp=$(O)/simba-remoto.nacp --romfsdir=romfs
$(O)/simba-remoto.nacp: ../pc/simba_remoto/versao.py Makefile
	@mkdir -p $(O)
	$(TOOLS)/nacptool --create "Simba Remoto" "Simba" "$(VERSAO)" $@ --titleid=$(TITULO)
$(O)/simba-remoto.elf: $(OBJ)
	$(CC) -specs=$(DEVKITPRO)/libnx/switch.specs -g $(ARCH) -Wl,--gc-sections $^ -L$(PORTLIBS)/lib -L$(DEVKITPRO)/libnx/lib $(LIBS) -o $@
$(O)/%.o: %.c fonte/nucleo.h
	@mkdir -p $(@D)
	$(CC) -g -O2 -Wall -Wextra -Wno-missing-field-initializers -ffunction-sections -fdata-sections $(ARCH) -D__SWITCH__ -I$(PORTLIBS)/include -I$(DEVKITPRO)/libnx/include -c $< -o $@
$(O)/simba-remoto.nso: $(O)/simba-remoto.elf
	$(TOOLS)/elf2nso $< $@
$(O)/simba-remoto.npdm: simba-remoto.json
	$(TOOLS)/npdmtool $< $@

linux: $(O)/simba-remoto-linux
$(O)/simba-remoto-linux: $(FONTES) fonte/nucleo.h
	@mkdir -p $(O)
	gcc -g -O1 -Wall -Wextra -fsanitize=address,undefined -I$(MBED)/include $(FONTES) $(MBED)/library/lib{mbedtls,mbedx509,mbedcrypto}.a -lSDL2 -lSDL2_ttf -lpthread -lm -o $@
clean:
	rm -rf $(O) simba-remoto.nro
.PHONY: linux clean
SHELL := /bin/bash
