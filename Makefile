SJASMPLUS ?= sjasmplus
PYTHON ?= python3
KICAD_CLI ?= kicad-cli
export SJASMPLUS
SCHEMATIC = docs/kicad/Z80-RevA.kicad_sch
APPS = build/ed.com build/info.com build/forth.com

.DELETE_ON_ERROR:
.PHONY: all test check-hardware run clean
all: build/boot.rom build/hello.bin build/cf.img

build:
	mkdir -p $@

build/boot.rom: rom/boot.asm rom/ata.asm | build
	$(SJASMPLUS) --raw=$@ $<

build/hello.bin: rom/hello.asm | build
	$(SJASMPLUS) --raw=$@ $<

build/kernel.bin: $(wildcard kernel/*.asm) include/minios.inc | build
	$(SJASMPLUS) --raw=$@ kernel/kernel.asm

build/%.com: apps/%.asm include/minios.inc | build
	$(SJASMPLUS) --raw=$@ $<

build/cf.img: build/kernel.bin $(APPS) tools/disk_image.py tools/minifs.py
	$(PYTHON) tools/disk_image.py $< $@ $(APPS)

test: all
	$(PYTHON) tools/emulator.py --test
	$(PYTHON) -m unittest discover -s tests -v

check-hardware: | build
	"$(KICAD_CLI)" sch erc --exit-code-violations -o build/board.erc "$(SCHEMATIC)"
	"$(KICAD_CLI)" sch export netlist --format kicadxml -o build/board.xml "$(SCHEMATIC)"
	$(PYTHON) tools/check_hardware.py build/board.xml

run: all
	$(PYTHON) tools/emulator.py --disk build/cf.img

clean:
	rm -rf build
