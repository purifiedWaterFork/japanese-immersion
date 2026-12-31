#!/usr/bin/env python3
"""Teach whisper.cpp v1.9.6 the 20,480-token Japanese vocabulary of whisper-ja-anime.

whisper.cpp derives special-token IDs from the standard multilingual vocabulary
size. This model keeps the standard order at different positions.
"""
from pathlib import Path
import sys

VOCAB = 20480


def replace(source, old, new):
    if source.count(old) != 1:
        sys.exit(f"patch.py: expected exactly one match for: {old!r}")
    return source.replace(old, new)


path = Path(sys.argv[1]) / "src" / "whisper.cpp"
source = path.read_text(encoding="utf-8")

source = replace(source,
    "        return n_vocab >= 51865;\n",
    f"        return n_vocab >= 51865 || n_vocab == {VOCAB};\n")

source = replace(source,
    "        return n_vocab - 51765 - (is_multilingual() ? 1 : 0);\n",
    f"        if (n_vocab == {VOCAB}) return 100;\n"
    "        return n_vocab - 51765 - (is_multilingual() ? 1 : 0);\n")

source = replace(source,
    "        if (vocab.is_multilingual()) {\n            vocab.token_eot++;\n",
    f"        if (vocab.n_vocab == {VOCAB}) {{\n"
    "            vocab.token_eot        = 18871;\n"
    "            vocab.token_sot        = 18872;\n"
    "            vocab.token_translate  = 18973;\n"
    "            vocab.token_transcribe = 18974;\n"
    "            vocab.token_solm       = 18975;\n"
    "            vocab.token_prev       = 18976;\n"
    "            vocab.token_nosp       = 18977;\n"
    "            vocab.token_not        = 18978;\n"
    "            vocab.token_beg        = 18979;\n"
    "        } else if (vocab.is_multilingual()) {\n            vocab.token_eot++;\n")

path.write_text(source, encoding="utf-8", newline="\n")
print("Patched", path)
