# Recipe translator (server)

`translate.py` is the translator behind `POST https://import.cravecircle.cc/translate-text`
(`{"texts": [...], "target_language": "hi"}` -> `{"texts": [...]}`, same order and count).
It runs inside the `cravecircle-whisper` container on the homelab
(`~/stacks/cravecircle/whisper-transcriber/app/translate.py`). This copy is the source of truth.

- Engines: Google first, MyMemory, then deep-translator. Strings go out 6 at a time.
- `GLOSSARY`: food words Google gets wrong without context ("toast" became "to roast", "sage"
  became "wise", "stock" became "shares"). Swapped for a placeholder before translating, put back
  after. `VERB_TOO` words only in short ingredient lines. Spanish/French/Italian/Portuguese only for
  "amount + food" lines.

## Change it

1. Edit `translate.py` here and add a case to `test_translate.py`.
2. `python3 -m unittest tools/translator/test_translate.py` (offline, no network).
3. Server access goes through Anas Sayed: copy the file to the path above (keep
   `translate.py.bak-YYYYMMDD`), then in `~/stacks/cravecircle/whisper-transcriber`:
   `docker compose build whisper-transcriber && docker compose up -d whisper-transcriber`,
   and check `https://import.cravecircle.cc/health`.
4. If the change improves translations already made, bump `LibraryLanguage.translatorVersion`
   in the app so every Library recipe is redone once.
