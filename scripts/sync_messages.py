#!/usr/bin/env python3
"""Recopie les traductions du site (apps/web/messages/*.json) dans Linigo/Resources/messages/web.

Les textes du site sont la référence : une clé nouvelle ou modifiée sur le site est reprise telle quelle.
Une clé qui n'existe plus sur le site est gardée (l'app peut encore s'en servir) et signalée.
Les textes propres à l'app (messages/app) ne sont pas touchés.

Usage : python scripts/sync_messages.py <dossier messages du site> [--check]
        --check : n'écrit rien, sort en erreur si la copie de l'app n'est pas à jour (pour le CI).
"""
import json
import sys
from pathlib import Path

LANGS = ["fr", "nl", "de", "en"]
APP = Path(__file__).resolve().parent.parent / "Linigo" / "Resources" / "messages" / "web"


def merge(app, site, path, stats):
    out = dict(app)
    for k, v in site.items():
        key = f"{path}{k}"
        if isinstance(v, dict):
            out[k] = merge(app.get(k, {}) if isinstance(app.get(k), dict) else {}, v, key + ".", stats)
        elif k not in app:
            stats["added"].append(key)
            out[k] = v
        elif app[k] != v:
            stats["changed"].append(key)
            out[k] = v
    for k in app:
        if k not in site and not isinstance(app[k], dict):
            stats["kept"].append(f"{path}{k}")
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    check = "--check" in sys.argv
    if not args:
        sys.exit(__doc__)
    site_dir = Path(args[0])
    dirty = False
    for lang in LANGS:
        site = json.loads((site_dir / f"{lang}.json").read_text(encoding="utf-8"))
        target = APP / f"{lang}.json"
        app = json.loads(target.read_text(encoding="utf-8"))
        stats = {"added": [], "changed": [], "kept": []}
        merged = merge(app, site, "", stats)
        print(f"{lang}: {len(stats['added'])} ajoutées, {len(stats['changed'])} modifiées, "
              f"{len(stats['kept'])} gardées (absentes du site)")
        if stats["added"] or stats["changed"]:
            dirty = True
            if not check:
                with open(target, "w", encoding="utf-8", newline="\n") as f:
                    f.write(json.dumps(merged, indent=2, ensure_ascii=False) + "\n")
    if check and dirty:
        sys.exit("Traductions de l'app en retard sur le site : lancez scripts/sync_messages.py")


if __name__ == "__main__":
    main()
