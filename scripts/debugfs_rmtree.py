"""Emit debugfs commands that delete directory trees inside an ext4 image (post-order)."""
import subprocess, sys
img, roots = sys.argv[1], sys.argv[2:]
def ls(path):
    out = subprocess.run(["debugfs", "-R", f"ls -p {path}", img], capture_output=True, text=True).stdout
    for line in out.splitlines():
        parts = line.strip().split("/")
        if len(parts) < 7 or parts[5] in (".", ".."):
            continue
        yield parts[5], int(parts[2], 8)
cmds = []
def walk(path):
    for name, mode in ls(path):
        p = f"{path}/{name}"
        if mode & 0o170000 == 0o040000:
            walk(p)
        else:
            cmds.append(f"rm {p}")
    cmds.append(f"rmdir {path}")
for r in roots:
    walk(r)
print("\n".join(cmds))
