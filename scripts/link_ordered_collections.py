"""Adds the OrderedCollections link that the pinned converter's manifest leaves out.

Used by CI for the app-level test build only. See .github/workflows/ci.yml.
"""

import os
import stat
import sys

DECLARED = '.product(name: "Collections", package: "swift-collections"),'
ADDED = '.product(name: "OrderedCollections", package: "swift-collections"),'
ANCHOR = '.target(name: "llama.cpp", condition: .when(traits: ["Zenzai", "ZenzaiCPU"])),'


def main(path):
    with open(path, encoding="utf-8") as file:
        manifest = file.read()
    start = manifest.find(ANCHOR)
    position = manifest.find(DECLARED, start) if start >= 0 else -1
    if position < 0:
        sys.exit("The converter manifest changed; check whether this workaround is still needed.")
    if ADDED not in manifest:
        end = position + len(DECLARED)
        manifest = manifest[:end] + " " + ADDED + manifest[end:]
        os.chmod(path, os.stat(path).st_mode | stat.S_IWUSR)
        with open(path, "w", encoding="utf-8") as file:
            file.write(manifest)
    print("OrderedCollections is linked for the converter module.")


if __name__ == "__main__":
    main(sys.argv[1])
