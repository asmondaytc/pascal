# pascal

Free Pascal isometric CRPG starter.

```
make        build bin/iso
make test   unit tests, then a few headless SDL frames
make run    open the window
```

Click a tile to walk. Arrows or WASD step. E talks to a neighbor or strikes an enemy. I opens the bag, C the sheet. F5 writes `save.txt`, F9 reads it back. Esc closes a panel, then quits.

The SDL2 bindings under `SDL2-for-Pascal-master/` are the vendored [SDL2-for-Pascal](https://github.com/PascalGameDevelopment/SDL2-for-Pascal) units, under the Mozilla Public License. `iso.pas` is the only game unit that calls SDL.
