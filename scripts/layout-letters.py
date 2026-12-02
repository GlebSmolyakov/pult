import argparse
import collections
import glob
import hashlib
import json
import math
import pathlib
import plistlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
ALPHABETS = {"en": "abcdefghijklmnopqrstuvwxyz", "ru": "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"}
KEYS_EN = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`"
KEYS_RU = "йцукенгшщзхъфывапролджэячсмитьбюё"
SLANG = "зафайли задеплой задеплоить закоммить запушь запушить смёржи смержить отревьюй пофиксить пофикси залогиниться апрувнуть заапрувь дейлик созвонимся бэклог фичу багу тикет тикеты релизнуть откатить заскринь".split()
RARE = 1
TARGET_MIN = 2
TARGET_SCORE = -7.5
MARGIN = 1.0


def russian_words():
    paths = set()
    for pattern in [
        "/System/Library/CoreServices/*.app/Contents/Resources/ru.lproj/*.strings",
        "/System/Library/Frameworks/*.framework/Resources/ru.lproj/*.strings",
        "/System/Library/Frameworks/*.framework/Versions/*/Resources/ru.lproj/*.strings",
        "/System/Library/PrivateFrameworks/*.framework/Resources/ru.lproj/*.strings",
        "/System/Library/PrivateFrameworks/*.framework/Versions/*/Resources/ru.lproj/*.strings",
    ]:
        paths.update(glob.glob(pattern))
    words = collections.Counter()
    for path in sorted(paths):
        data = pathlib.Path(path).read_bytes()
        try:
            values = plistlib.loads(data).values()
        except (ValueError, plistlib.InvalidFileException):
            try:
                text = data.decode("utf-16" if data.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig")
            except UnicodeError:
                continue
            values = re.findall(r'=\s*"((?:\\.|[^"\\])*)"\s*;', text)
        for value in values:
            if isinstance(value, str):
                words.update(re.findall("[а-яё]+", value.lower()))
    return words, len(paths)


def held_out(word):
    return hashlib.sha256(word.encode()).digest()[0] % 5 == 0


def counts(words, language):
    alphabet = ALPHABETS[language]
    pairs = collections.Counter()
    for word, frequency in words.items():
        if not held_out(word) and len(word) >= 2 and all(letter in alphabet for letter in word):
            for pair in zip(word, word[1:]):
                pairs["".join(pair)] += min(frequency, 20)
    return [pairs[a + b] for a in alphabet for b in alphabet]


def score(word, language, tables):
    alphabet = ALPHABETS[language]
    indexes = {letter: i for i, letter in enumerate(alphabet)}
    values = tables[language]
    pairs = [values[indexes[a] * len(alphabet) + indexes[b]] if a in indexes and b in indexes else 0 for a, b in zip(word, word[1:])]
    if not pairs:
        return -100, 0
    total = sum(values) + 0.1 * len(values)
    return sum(math.log((value + 0.1) / total) for value in pairs) / len(pairs), min(pairs)


def convert(word, language):
    return word.translate(str.maketrans(KEYS_EN, KEYS_RU) if language == "en" else str.maketrans(KEYS_RU, KEYS_EN))


def accepts(original, language, tables):
    alternate = convert(original, language)
    other = "ru" if language == "en" else "en"
    if len(original) < 4 or any(letter not in ALPHABETS[other] for letter in alternate):
        return False
    source_score, source_min = score(original, language, tables)
    target_score, target_min = score(alternate, other, tables)
    return source_min <= RARE and target_min >= TARGET_MIN and target_score >= TARGET_SCORE and target_score - source_score >= MARGIN


def negative_words(dictionary):
    commands = set()
    for directory in ["/bin", "/usr/bin", "/usr/sbin", "/opt/homebrew/bin"]:
        path = pathlib.Path(directory)
        if path.is_dir():
            commands.update(item.name.lower() for item in path.iterdir() if item.is_file())
    identifiers = set()
    for path in sorted((ROOT / "Sources").glob("*/*.swift")):
        text = path.read_text()
        text = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*[\s\S]*?\*/', " ", text)
        for token in re.findall(r"\b[A-Za-z][A-Za-z0-9_]*\b", text):
            identifiers.update(part.lower() for part in re.findall(r"[A-Z]+(?=[A-Z][a-z]|$)|[A-Z]?[a-z]+", token))
    eligible = lambda words: sorted(word for word in words if len(word) >= 4 and re.fullmatch("[a-z]+", word) and word not in dictionary)
    return eligible(commands), eligible(identifiers)


def generate(tables):
    lines = ["import Foundation", "", "extension LayoutLetters {"]
    for language in ["en", "ru"]:
        name = "english" if language == "en" else "russian"
        lines.append(f"    static let {name}Counts: [UInt32] = [")
        values = tables[language]
        width = len(ALPHABETS[language])
        for start in range(0, len(values), width):
            lines.append("        " + ", ".join(map(str, values[start:start + width])) + ",")
        lines.append("    ]")
    lines.append("}")
    (ROOT / "Sources/LayoutModule/LayoutLetterCounts.swift").write_text("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--samples", type=pathlib.Path)
    args = parser.parse_args()
    english = collections.Counter(word.lower() for word in pathlib.Path("/usr/share/dict/words").read_text().splitlines() if re.fullmatch("[A-Za-z]+", word))
    russian, files = russian_words()
    tables = {"en": counts(english, "en"), "ru": counts(russian, "ru")}
    commands, identifiers = negative_words(english)
    negatives = sorted(set(commands + identifiers))
    positives = sorted(word for word in russian if held_out(word) and len(word) >= 4)
    report = {"russian_files": files, "russian_types": len(russian), "english_types": len(english), "train_ru": sum(not held_out(word) for word in russian), "holdout_ru": len(positives)}
    for name, words in [("commands_oov", commands), ("identifiers_oov", identifiers), ("negative_oov", negatives)]:
        hits = [word for word in words if accepts(word, "en", tables)]
        report[name] = {"total": len(words), "converted": len(hits), "percent": round(100 * len(hits) / max(1, len(words)), 3), "hits": hits}
    for name, words in [("russian_holdout", positives), ("slang", SLANG)]:
        hits = [word for word in words if accepts(convert(word, "ru"), "en", tables)]
        report[name] = {"total": len(words), "converted": len(hits), "percent": round(100 * len(hits) / max(1, len(words)), 3)}
    report["slang_missed"] = [word for word in SLANG if not accepts(convert(word, "ru"), "en", tables)]
    report["thresholds"] = {"source_pair_at_most": RARE, "target_pair_at_least": TARGET_MIN, "target_mean_log_probability": TARGET_SCORE, "margin": MARGIN}
    report["zafaili_scores"] = {lang: score(word, lang, tables) for lang, word in [("en", "pfafqkb"), ("ru", "зафайли")]}
    if args.write:
        generate(tables)
    if args.samples:
        args.samples.write_text(json.dumps({"negative": negatives, "russian": positives, "slang": SLANG, "english": sorted(word for word in english if held_out(word) and len(word) >= 4)}, ensure_ascii=False))
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
