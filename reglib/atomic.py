#!/usr/bin/env python3
"""atomic.py -- the one way this tool replaces a file it may already have.

Why this module exists
----------------------
``open(path, "w")`` truncates BEFORE the caller writes a byte. Every renderer
in ``reg`` is round-trip checked and RAISES on output its own parser would not
read back, so rendering inside the ``with`` block turns a refusal that should
have changed nothing into a zero-byte file where the old content used to be.
That is the worst shape of failure this tool has: the repo still looks
initialised, the linter reports ``0 record(s), no findings`` at exit 0, and the
only evidence is a file that is now empty.

The fix -- render first, open second -- was found and written down three
separate times (3865c33 for ``.reg/config``, 4588184 for the capture meta
sidecar, 7e45640 for ``Store.write``), each time as a comment beside one call
site, and ``add_tools`` was still rendering inside ``open(..., "w")`` when the
2026-09-10 audit went looking. An ordering rule that has to be remembered at
every new call site is not a rule, it is a recurring bug. So the ordering stops
being advice: this module takes the FINISHED text, and there is no way to hand
it a renderer.

What it guarantees, and what it does not
----------------------------------------
The temp file is created in the TARGET's directory (``os.replace`` is only
atomic within one filesystem), is ``fsync``ed, and is then either renamed over
the target (``overwrite=True``) or hard-linked into place (``overwrite=False``,
which fails with ``FileExistsError`` if anything is already there -- the
write-once guard ``Store.write`` needs for a record, whose body is prose no
other copy holds). On ANY failure the temp file is removed and the original is
still on disk, byte for byte.

Two behaviours are worth knowing before calling it:

* ``fsync`` failures PROPAGATE. A write this module could not commit durably is
  one it must not report as done; swallowing ``OSError`` here would be the
  silent-degradation shape the registry exists to record.
* ``os.replace`` replaces a SYMLINK rather than following it to the target,
  which is the one way this differs from ``open(path, "w")``. No caller writes
  through a symlink -- ``.reg/config``, ``.reg/tools``, the capture files and
  the records are all real files in the repo -- and replacing the link is the
  safer reading of "write this file" anyway.

The mode is carried over from the file being replaced, or derived from the
umask exactly as ``open(path, "w")`` would derive it. Without that step every
rewritten file would silently become ``0600``: ``tempfile`` creates private
files, and a git-tracked ``.reg/tools`` losing its group and other read bits is
a change git does not even show.
"""
from __future__ import annotations

import os
import stat

__all__ = ["atomic_write_text"]


def _target_mode(path: str) -> int:
    """The permission bits the finished file should carry.

    The file being replaced is the authority when there is one. When there is
    not, this reproduces what `open(path, "w")` would have created -- 0666
    minus the umask -- because the alternative is `tempfile`'s 0600 and a
    payload file that quietly stops being world-readable.
    """
    try:
        return stat.S_IMODE(os.stat(path).st_mode)
    except OSError:
        mask = os.umask(0)
        os.umask(mask)
        return 0o666 & ~mask


def atomic_write_text(path: str, text: str, *, overwrite: bool = True,
                      encoding: str = "utf-8") -> None:
    """Put `text` at `path`, or leave whatever is there untouched.

    Rendering is the CALLER's job and has already happened by the time this is
    reached -- that is the entire point, see the module docstring.

    `overwrite=False` refuses an existing path with `FileExistsError` (an
    `OSError`, so callers already reporting `OSError` need no new clause). It
    needs a filesystem with hard links; see the comment at the `os.link` and
    ASMP-0256. The
    directory must exist; this creates the file, never the tree, so a caller
    that means to create a directory says `os.makedirs` itself and a typo in a
    path does not silently grow one.
    """
    # Function-scope on purpose: see the note on `import ast` in anchors.py.
    # `tempfile` is ~2 ms and only a command that WRITES gets here; `query`,
    # `lint` and `hook` never do.
    import tempfile

    directory = os.path.dirname(path) or "."
    mode = _target_mode(path)
    fh = tempfile.NamedTemporaryFile(
        mode="w", encoding=encoding, dir=directory,
        prefix="." + os.path.basename(path) + ".", suffix=".tmp", delete=False)
    tmp = fh.name
    try:
        with fh:
            fh.write(text)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, mode)
        if overwrite:
            os.replace(tmp, path)
        else:
            # `os.link` is the write-once primitive: it fails with
            # FileExistsError if `path` exists, and it does so in the same
            # syscall that creates the name, so there is no window between a
            # check and a write. `O_EXCL` on the target would give the same
            # exclusion but then write into the file it just created, which is
            # the non-atomic half this module exists to remove.
            #
            # It therefore REQUIRES hard links -- not only on collision, on
            # every call. A record directory on a filesystem without them
            # (FAT, exFAT, some SMB and NFS exports) fails here with EPERM or
            # ENOTSUP for every `reg new`, and nothing falls back: the only
            # fallback is O_EXCL plus a write, the non-atomic half above.
            # ASMP-0256 records the assumption and how to check a mount.
            os.link(tmp, path)
            # Past this point the write HAS happened -- `path` and `tmp` are
            # one inode -- so dropping the temp name is best-effort. Letting it
            # raise here would report a completed write as a failed one.
            try:
                os.unlink(tmp)
            except OSError:
                pass
    except BaseException:
        # Every failure branch, including a KeyboardInterrupt mid-write: the
        # temp file is this call's litter and nothing else will ever look at
        # it. Removing it is best-effort in turn -- there is nothing useful to
        # do if that fails, and the original file is intact either way, which
        # is the guarantee callers were given.
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
