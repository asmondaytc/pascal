# Free Pascal isometric CRPG starter.
#   make        build bin/iso
#   make test   unit tests, then a few headless SDL frames
#   make run    open the window
# Click a tile to walk. Arrows or WASD step. E talks or attacks.
# I bag, C sheet. F5 saves, F9 loads. Esc closes a panel, then quits.

FPC      := fpc
SDL_UNITS := SDL2-for-Pascal-master/units
LIBDIR   := /usr/lib/x86_64-linux-gnu
# -g keeps line numbers so gdb can stop on a source line (tools/pkgdb).
FLAGS    := -Mobjfpc -Sh -g -FUlib -FEbin
SDL_FLAGS := $(FLAGS) -Fu$(SDL_UNITS) -Fl$(LIBDIR)

.PHONY: all test run clean

all: bin/iso

UNITS := src/isomath.pas src/map.pas src/entity.pas src/path.pas src/items.pas src/talk.pas src/resolve.pas src/story.pas src/save.pas src/actors.pas src/place.pas src/fuzzy.pas

bin/iso: src/iso.pas $(UNITS) Makefile
	mkdir -p bin lib
	$(FPC) $(SDL_FLAGS) src/iso.pas

bin/testiso: src/testiso.pas $(UNITS) Makefile
	mkdir -p bin lib
	$(FPC) $(FLAGS) src/testiso.pas

test: bin/testiso bin/iso
	./bin/testiso
	SDL_VIDEODRIVER=dummy SDL_RENDER_DRIVER=software ./bin/iso --frames 2

run: bin/iso
	./bin/iso

clean:
	rm -rf bin lib
