# Changes to deps/ish (the Linux layer)

`deps/ish` is not tracked here, so our changes to it live in this folder as patches.

- `netblock.patch`: the owner's block list for the shell (`fs/netblock.h`). Apply inside `deps/ish` with
  `git apply ../ish-patch/netblock.patch`, then rebuild with
  `ninja -C build-ios libish.a libish_emu.a libfakefs.a`, copy the three libraries to `deps/libs/`
  and `fs/netblock.h` to `deps/include/ish/fs/`.
