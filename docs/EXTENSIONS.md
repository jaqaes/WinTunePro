# WinTunePro 20 — rozszerzenia (dla twórców) / Extensions (for authors)

English version below.

## 1. Czym jest rozszerzenie

Rozszerzenie to **jeden plik JSON z danymi**. Nie zawiera kodu i nic nie uruchamia samo. Może mieć:

- **profile optymalizacji** — wbudowany profil bazowy WinTunePro z dodanymi (`include`) albo wykluczonymi (`exclude`) akcjami z katalogu WinTunePro;
- **receptury diagnostyczne** — listę odczytów z zamkniętej listy kontroli (tylko odczyt), z komunikatem, gdy warunek jest spełniony.

Czego rozszerzenie **nie** może:

- uruchomić PowerShella, programu, polecenia ani skryptu (nie ma takiego pola — każde nieznane pole odrzuca plik: `ext_unknown_field`);
- dodać własnej akcji zmieniającej system — profil może tylko wskazać akcje, które już są w katalogu WinTunePro;
- ominąć polityki bezpieczeństwa — akcja zablokowana przez silnik (`Blocked`, `Invalid`) nie może być dodana (`ext_blocked_action`);
- zmienić czegokolwiek bez zgody — profil przechodzi przez zwykły podgląd, wybór pozycji, wpisanie `YES`, dziennik i Odzyskiwanie;
- czytać rejestru poza `HKLM:\SOFTWARE` i `HKCU:\SOFTWARE`.

## 2. Cykl życia w programie

Strona **Historia → Extension Manager · Rozszerzenia**:

1. **Importuj…** — program sprawdza paczkę (format, SHA-256, schemat, zgodność wersji, katalog akcji, uprawnienia) i pokazuje opis, uprawnienia i zawartość. Instalacja dopiero po **Tak**. Zainstalowany zostaje dokładnie ten plik, który był pokazany (ten sam skrót SHA-256; inaczej `ext_changed_since_review`).
2. Nowe albo zaktualizowane rozszerzenie jest **wyłączone**.
3. **Włącz / wyłącz** — przy włączaniu program ponownie sprawdza plik, pokazuje uprawnienia i wymaga wpisania `YES`.
4. Profile i receptury włączonych rozszerzeń są na liście niżej:
   - **Podgląd profilu** — plan profilu bazowego z dodanymi akcjami; wykluczone akcje są widoczne, ale nie da się ich zaznaczyć;
   - **Zastosuj profil…** — tylko gdy rozszerzenie deklaruje `profile:apply`; podgląd starszy niż 10 minut jest robiony od nowa; potem wybór pozycji i `YES`; tuż przed zmianą silnik sprawdza znowu, że rozszerzenie jest włączone, niezmienione i ma `profile:apply`;
   - **Uruchom recepturę** — tylko odczyt; każda linia pokazuje zmierzoną wartość.
5. **Eksportuj…** zapisuje zainstalowaną paczkę bajt w bajt (z jej SHA-256). **Odinstaluj** usuwa plik i wpis. **Historia rozszerzeń** pokazuje 50 ostatnich z 200 zapisanych zdarzeń (instalacja, aktualizacja, włączenie, wyłączenie, eksport, receptura, zastosowanie, usunięcie).
6. Przy każdym odczycie listy program porównuje zapisany plik ze skrótem zatwierdzonym przy instalacji. Zmieniony plik ma stan **uszkodzone** i nie działa.

Dane: `%LOCALAPPDATA%\WinTunePro\v20-preview\extensions\` (`state.json`, `history.json`, `installed\<id>.json`).

## 3. Paczka (plik do importu)

Program importuje tylko **paczkę** — kopertę z manifestem i jego skrótem:

```json
{
  "Schema": "wtp20.extension-package/1",
  "Payload": "<cały tekst manifestu jako napis JSON>",
  "Sha256": "<SHA-256 tekstu Payload w UTF-8, 64 znaki hex>"
}
```

- Schemat koperty: `wtp20.extension-package/1` (pola `Schema`, `Payload`, `Sha256`; inne pola są odrzucane).
- Sam manifest (z polem `schema`) jest odrzucany: `ext_not_package`.
- Skrót niezgodny z `Payload`: `ext_integrity`.
- Największy plik: 256 KB (`ext_too_large`).

Najprościej: napisz `manifest.json`, a potem w programie kliknij **Spakuj manifest… (dla twórców)**. Program sprawdzi manifest tak samo jak przy imporcie i zapisze paczkę obok, z policzonym SHA-256. Skrót to SHA-256 bajtów UTF-8 tekstu `Payload` (bez BOM), zapisany wielkimi literami hex; przy imporcie wielkość liter nie ma znaczenia.

Skrót chroni przed przypadkowym uszkodzeniem i zmianą pliku po zatwierdzeniu. **Nie jest podpisem autora** — o zaufaniu do źródła decydujesz, czytając uprawnienia i zawartość przed instalacją.

## 4. Manifest

```json
{
  "schema": "wtp20.extension/1",
  "id": "org.example.quiet-office",
  "name": { "pl": "Ciche biuro", "en": "Quiet office" },
  "version": "1.0.0",
  "author": "Autor",
  "description": { "pl": "…", "en": "…" },
  "license": "MIT",
  "homepage": "https://example.org",
  "requires": { "wintunepro": { "min": "20.0.0", "max": "20.99.99" } },
  "permissions": [ "profile:preview", "read:performance" ],
  "profiles": [ ],
  "recipes": [ ]
}
```

| Pole | Wymagane | Zasady |
|---|---|---|
| `schema` | tak | dokładnie `wtp20.extension/1` (inna wartość: `ext_schema_version`) |
| `id` | tak | małe litery i cyfry, 2–8 członów oddzielonych `.` lub `-`, do 64 znaków, np. `org.example.quiet-office` |
| `name` | tak | tekst `{ "pl"?, "en" }` — `en` wymagany, do 80 znaków |
| `version` | tak | `główna.pomocnicza.poprawka`, np. `1.2.0` |
| `author` | tak | do 120 znaków |
| `description` | nie | tekst `{ "pl"?, "en" }`, do 1000 znaków |
| `license` | nie | do 200 znaków |
| `homepage` | nie | tylko `https://…`, do 200 znaków |
| `requires.wintunepro.min` / `max` | tak | wersje `x.y.z`; WinTunePro sprawdza swoją wersję (bez dopisku beta/rc) — poza zakresem: `ext_incompatible` |
| `permissions` | tak | lista z tabeli w p. 7, bez powtórzeń, do 12 |
| `profiles` | nie* | do 20 profili |
| `recipes` | nie* | do 20 receptur |

\* Musi być co najmniej jeden profil albo jedna receptura (`ext_empty`).

Wielkość liter w nazwach pól ma znaczenie. Każde pole spoza tabeli odrzuca plik (`ext_unknown_field`). Teksty nie mogą zawierać znaków sterujących.

## 5. Profil optymalizacji

```json
{
  "id": "quiet-office",
  "name": { "pl": "Ciche biuro", "en": "Quiet office" },
  "description": { "pl": "…", "en": "…" },
  "base": "balanced",
  "include": [ "privacy.disable_lock_screen_overlay_suggestions" ],
  "exclude": [ "service.wersvc.manual" ]
}
```

| Pole | Wymagane | Zasady |
|---|---|---|
| `id` | tak | `a-z`, `0-9`, `-`; 2–40 znaków; unikalne w rozszerzeniu |
| `name` | tak | tekst, do 80 znaków |
| `description` | nie | tekst, do 600 znaków |
| `base` | tak | wbudowany profil: `safe`, `balanced`, `gaming`, `performance`, `workstation`, `low-end`, `laptop`, `laptop-gaming-safe`, `gaming-laptop`, `office-laptop`, `low-ram`, `battery-saver`, `snappy`, `maximum`, `ultra-performance`, `privacy`, `auto-safe`, `auto-full`. Profile tylko do podglądu (`ultra-debloat`, `comprehensive`, `extreme-lab`) nie mogą być bazą (`ext_unknown_base`). |
| `include` | nie** | do 40 identyfikatorów akcji z katalogu WinTunePro |
| `exclude` | nie** | do 80 identyfikatorów akcji z katalogu WinTunePro |

\** Co najmniej jedna z list musi być niepusta. Ta sama akcja nie może być w obu listach ani dwa razy w jednej (`ext_duplicate`).

- Identyfikatory akcji są w plikach `data\v18\actions\*.json` programu (pole `id`) i w podglądzie każdego profilu. Nieznana akcja: `ext_unknown_action`.
- Akcje z `include` przechodzą przez politykę bezpieczeństwa silnika. Akcja zablokowana: `ext_blocked_action`. Akcja, która nie pasuje do danego komputera, jest w podglądzie pokazana jako niedostępna — tak samo jak w profilach wbudowanych.
- Profil wymaga uprawnienia `profile:preview`. Do przycisku **Zastosuj profil…** potrzebne jest też `profile:apply`; bez niego profil jest tylko do podglądu.

## 6. Receptura diagnostyczna

```json
{
  "id": "slow-pc",
  "name": { "pl": "Wolny komputer", "en": "Slow PC" },
  "description": { "pl": "…", "en": "…" },
  "steps": [
    { "check": "load", "metric": "Cpu", "op": "gt", "value": 85, "level": "warn",
      "message": { "pl": "Procesor jest mocno obciążony.", "en": "The processor is busy." } }
  ]
}
```

Receptura: `id` (jak w profilu), `name`, `description` (opcjonalnie), `steps` — 1 do 30 kroków.

Każdy krok ma pola: `check` (wymagane), `op` (wymagane), `message` (wymagane, tekst do 300 znaków), `value`, `level` (`warn` — znak `!`, domyślnie; `info` — znak `i`) oraz pola danej kontroli. Wynik linii:

- `!` / `i` — warunek spełniony, z komunikatem i zmierzoną wartością;
- `✓` — warunek niespełniony, ze zmierzoną wartością;
- `—` — brak danych (np. brak usługi, licznik niedostępny).

| `check` | Pola dodatkowe | `op` | `value` | Uprawnienie |
|---|---|---|---|---|
| `load` | `metric`: `Cpu`, `Gpu`, `Ram`, `Disk` | `gt`, `lt` | 0–100 (%; mediana 3 odczytów w ~1 s) | `read:performance` |
| `power-source` | — | `eq`, `ne` | `ac`, `battery` | `read:power` |
| `power-plan` | — | `eq`, `ne` | GUID planu małymi literami | `read:power` |
| `service` | `name` (nazwa usługi), `field`: `status` lub `startType` | `eq`, `ne` | `status`: `Running`, `Stopped`; `startType`: `Automatic`, `Manual`, `Disabled` | `read:services` |
| `startup-count` | — | `gt`, `lt` | 0–500 (włączone wpisy autostartu) | `read:startup` |
| `disk-free` | — | `gt`, `lt` | 0–100 (% wolnego na dysku systemowym) | `read:hardware` |
| `memory-total` | — | `gt`, `lt` | 0–4096 (GB pamięci RAM) | `read:hardware` |
| `registry` | `path` (`HKLM:\SOFTWARE\…` lub `HKCU:\SOFTWARE\…`, bez `..`), `name` (nazwa wartości; `""` = wartość domyślna) | `eq`, `ne`, `exists`, `missing` | przy `eq`/`ne`: napis do 260 znaków albo liczba 0–4294967295 | `read:registry` |
| `process` | `name` (nazwa procesu bez `.exe`) | `exists`, `missing` | — | `read:processes` |

Proces jest szukany tylko w bieżącej sesji użytkownika. Brak klucza lub wartości rejestru spełnia `missing` i `ne`.

## 7. Uprawnienia

| Uprawnienie | Co pozwala |
|---|---|
| `profile:preview` | pokazać plan profilu (wymagane, gdy są profile) |
| `profile:apply` | zastosować profil po wyborze pozycji i `YES` (opcjonalne) |
| `read:performance` | odczyt obciążenia CPU, GPU, RAM, dysku |
| `read:power` | odczyt źródła zasilania i aktywnego planu |
| `read:services` | odczyt stanu i typu uruchamiania usług |
| `read:startup` | odczyt liczby programów w autostarcie |
| `read:hardware` | odczyt wolnego miejsca na dysku systemowym i ilości RAM |
| `read:registry` | odczyt wartości z `HKLM:\SOFTWARE` i `HKCU:\SOFTWARE` |
| `read:processes` | sprawdzenie, czy proces działa w bieżącej sesji |

Lista uprawnień musi **dokładnie** odpowiadać temu, czego rozszerzenie używa: brakujące — `ext_permission_missing`, nadmiarowe — `ext_permission_unused` (wyjątek: `profile:apply`, ale tylko gdy są profile). Dzięki temu lista pokazana przy włączaniu jest prawdziwa.

## 8. Wersje i zgodność

- Import tej samej wersji z tym samym SHA-256 nic nie robi („już zainstalowane”).
- Ta sama wersja z inną treścią jest odrzucana (`ext_same_version_changed`) — zmień numer wersji.
- Wyższa wersja to aktualizacja: plik jest zastąpiony, a rozszerzenie znów jest **wyłączone**, aż użytkownik zatwierdzi uprawnienia.
- Niższa wersja jest odrzucana (`ext_downgrade`). Aby wrócić do starszej, odinstaluj i zainstaluj ponownie.
- `requires.wintunepro` jest sprawdzane przy imporcie i przy każdym użyciu. Gdy WinTunePro wyjdzie poza zakres, rozszerzenie ma stan **niezgodne** i nie działa.
- Nowy schemat (`wtp20.extension/2` itd.) będzie miał nowy numer; ta wersja programu przyjmuje tylko `/1`.

## 9. Przykład

- `docs\extensions\example-manifest.json` — manifest z profilem `quiet-office` i recepturą `slow-pc` (8 kroków, wszystkie kontrole odczytu);
- `docs\extensions\example.wtpext.json` — ta sama treść jako paczka do importu.

Sprawdzenie bez programu (PowerShell 5.1):

```powershell
$p = Get-Content .\example.wtpext.json -Raw | ConvertFrom-Json
$sha = [Security.Cryptography.SHA256]::Create()
[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($p.Payload))).Replace('-','') -eq $p.Sha256.ToUpper()
```

## 10. Kody błędów

| Kod | Znaczenie |
|---|---|
| `ext_not_json` | plik nie jest poprawnym JSON |
| `ext_not_package` | to nie jest paczka (np. sam manifest) |
| `ext_integrity` | SHA-256 nie zgadza się z treścią |
| `ext_too_large` | plik większy niż 256 KB |
| `ext_schema`, `ext_schema_version` | niepoprawne pole albo nieznana wersja schematu |
| `ext_unknown_field` | pole spoza specyfikacji |
| `ext_limits` | za dużo elementów listy |
| `ext_empty` | brak profili i receptur albo pusty profil lub receptura |
| `ext_duplicate` | powtórzony identyfikator albo akcja |
| `ext_incompatible` | wersja WinTunePro poza `requires` |
| `ext_unknown_base`, `ext_unknown_action`, `ext_blocked_action` | błędna baza, akcja spoza katalogu, akcja zablokowana |
| `ext_unknown_check`, `ext_unknown_permission` | kontrola lub uprawnienie spoza listy |
| `ext_permission_missing`, `ext_permission_unused` | uprawnienia nie odpowiadają użyciu |
| `ext_downgrade`, `ext_same_version_changed` | błąd wersji przy aktualizacji |
| `ext_changed_since_review` | plik zmienił się od pokazania |
| `ext_disabled`, `ext_preview_only` | rozszerzenie wyłączone; profil bez `profile:apply` |

---

# English

## What an extension is

An extension is **one JSON data file**. It has no code and runs nothing by itself. It can hold:

- **optimization profiles**: a built-in WinTunePro base profile plus catalog actions to add (`include`) or leave out (`exclude`);
- **diagnostic recipes**: read-only checks from a closed list, each with a message shown when its condition holds.

It cannot run PowerShell, a program or a command (there is no such field, and any unknown field rejects the file), add its own system-changing action, bypass the engine's safety policy (`ext_blocked_action`), change anything without the normal preview, selection, typed `YES`, journal and Recovery, or read the registry outside `HKLM:\SOFTWARE` and `HKCU:\SOFTWARE`.

## In the app

On the **History → Extension Manager** page:

1. **Import…** validates the package (envelope, SHA-256, schema, version range, action catalog, permissions) and shows its description, permissions and content. Installation happens only after **Yes**, and only for the same file that was shown (same SHA-256).
2. A new or upgraded extension is **off**.
3. **Turn on / off**: turning it on checks the file again, shows the permissions and requires a typed `YES`.
4. Profiles and recipes of enabled extensions appear in the lower list. **Preview profile** shows the plan; excluded actions cannot be ticked. **Apply profile…** needs `profile:apply`, a preview no older than 10 minutes, a selection and `YES`; right before the change, the engine checks again that the extension is on, unchanged and has `profile:apply`. **Run recipe** only reads.
5. **Export…** writes the installed package byte for byte. **Uninstall** removes it. **Extension history** shows the last 50 of up to 200 saved events. Action ids are the `id` fields in the app's `data\v18\actions\*.json` files.
6. Each listing compares the stored file with the digest approved at install time. A changed file is **damaged** and does nothing.

Data lives in `%LOCALAPPDATA%\WinTunePro\v20-preview\extensions\`.

## Package

```json
{ "Schema": "wtp20.extension-package/1", "Payload": "<manifest text>", "Sha256": "<SHA-256 of the UTF-8 Payload, 64 hex>" }
```

A bare manifest is refused (`ext_not_package`); a wrong digest gives `ext_integrity`; the limit is 256 KB. Write `manifest.json` and use **Pack manifest… (for authors)**: the app validates it like an import and writes the package with its SHA-256. The digest detects damage and changes after approval; it is **not an author signature**.

## Manifest, profiles, recipes, permissions

The fields, limits, checks, operators and permissions are the same as in sections 4–7 above (the tables use field names that are identical in both languages). In short:

- manifest: `schema` = `wtp20.extension/1`, `id`, `name` (`en` required), `version` (`x.y.z`), `author`, `requires.wintunepro.min`/`max`, `permissions`; optional `description`, `license`, `homepage` (https), `profiles` (≤20), `recipes` (≤20); at least one profile or recipe;
- profile: `id`, `name`, `base` (a built-in executable profile), `include` (≤40) and/or `exclude` (≤80) catalog action ids;
- recipe: `id`, `name`, `steps` (1–30); step checks `load`, `power-source`, `power-plan`, `service`, `startup-count`, `disk-free`, `memory-total`, `registry`, `process`; result marks `!` (warn), `i` (info), `✓` (not met), `—` (no data);
- permissions must match exactly what the extension uses (`profile:apply` is optional and needs a profile).

## Versions

The same version with the same digest is a no-op; the same version with other content is refused; a higher version upgrades and turns the extension off until approved again; a lower version is refused. `requires.wintunepro` is checked at import and on every use; out of range means **incompatible**.

## Example

`docs\extensions\example-manifest.json` (manifest) and `docs\extensions\example.wtpext.json` (package to import).
