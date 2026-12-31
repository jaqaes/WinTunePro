# WinTunePro 20.0.0

ULTIMATE Edition. Zobacz docs/ULTIMATE.md (funkcje wersji 20), docs/EXTENSIONS.md oraz docs/TEST-RESULTS.txt.

> [!WARNING]
> **PL — przed uruchomieniem**
> Program **nie jest podpisany cyfrowo** (brak podpisu Authenticode), więc Windows lub antywirus może pokazać ostrzeżenie.
> **Przed użyciem utwórz punkt przywracania systemu** (Start → „Utwórz punkt przywracania” → Utwórz).
> Wymagany **Windows PowerShell 5.1** (jest w Windows 10 i 11).
> Testy automatyczne przeszły 15.12.2026 na Windows 11 Pro (kompilacja 26300) na koncie standardowym. Debloat Ultra uruchomiony jako administrator doszedł wtedy do końca bez błędów. Windows 10 nie był sprawdzany. Szczegóły i zmiany po tych testach: docs/TEST-RESULTS.txt.
> Błędy zgłaszaj tutaj: https://github.com/jaqaes/WinTunePro/issues

> [!WARNING]
> **EN — before launch**
> The program is **not digitally signed** (no Authenticode signature), so Windows or antivirus software may show a warning.
> **Create a system restore point before use** (Start → "Create a restore point" → Create).
> Requires **Windows PowerShell 5.1** (included in Windows 10 and 11).
> The automated tests passed on 15 December 2026 on Windows 11 Pro (build 26300) under a standard account. Ultra Debloat, run as administrator, finished without errors that day. Windows 10 was not tested. Details and later changes: docs/TEST-RESULTS.txt.
> Report bugs here: https://github.com/jaqaes/WinTunePro/issues

## Pobranie / Download

PL: Pobierz `WinTunePro-20.0.0.zip` z zakładki Releases. Sprawdź sumę:

EN: Download `WinTunePro-20.0.0.zip` from Releases. Check the hash:

```powershell
Get-FileHash .\WinTunePro-20.0.0.zip -Algorithm SHA256
```

PL: Wynik musi być równy sumie SHA-256 podanej w opisie wydania. Rozpakuj cały ZIP do nowego folderu i uruchom `Start-WinTunePro.bat`.

EN: The result must match the SHA-256 given in the release description. Extract the whole ZIP to a new folder and run `Start-WinTunePro.bat`.

## Dokumenty / Documents

- `README.txt` — opis programu / program overview (PL/EN)
- `TESTING.txt` — instrukcja testów / testing guide (PL)
- `docs/RELEASE.txt` — zakres wydania / release scope
- `docs/AUDIT-CHANGES.json` — rejestr zmian z trwałymi ID / change register with stable IDs

## Wersja 20 / Version 20

[Historia zmian / Changelog](CHANGELOG.md)

## Debloat — ręczny czy wyłączony / Manual or Disabled

PL: Debloat Maksymalny i Ultra ustawiają usługi z listy (m.in. DiagTrack, dmwappushservice, MapsBroker, RetailDemo, PcaSvc, TrkWks) na typ startu „wyłączony”: nic ich nie uruchomi, dopóki nie klikniesz **Przywróć Debloat**. Lokalizacja (lfsvc) i Raportowanie błędów (WerSvc) są w oknie zgody zaznaczone z góry i możesz je odznaczyć. Pozostałe usługi (np. WSearch, DoSvc, WpnService) oraz Debloat Agresywny stały i Debloat czasowy ustawiają „ręczny”: usługa jest zatrzymana, ale Windows może ją znów uruchomić, gdy jej potrzebuje (po kilku minutach albo po restarcie). Debloat Standard i Agresywny „do restartu” tylko zatrzymują usługi i nie zmieniają typu startu. Komunikatory, chmura, launchery (gdy nie działa gra) i programy w tle są w oknie zgody **zaznaczone z góry** i zostaną zamknięte; przeglądarki oraz programy myszy, podświetlenia i wentylatorów są niezaznaczone. Usługi producenta sterujące sprzętem (klawisze Fn, wentylatory, limit ładowania baterii) nigdy nie są zaznaczone z góry.

EN: Maximum and Ultra Debloat set the listed services (DiagTrack, dmwappushservice, MapsBroker, RetailDemo, PcaSvc, TrkWks and others) to startup type Disabled: nothing starts them until you click **Restore Debloat**. Location (lfsvc) and Error Reporting (WerSvc) are ticked in advance in the consent window and you can untick them. The other services (for example WSearch, DoSvc, WpnService) and persistent Aggressive and timed Debloat use Manual: the service is stopped, but Windows can start it again when it needs it (after a few minutes or after a restart). Standard Debloat, and Aggressive until restart, only stop services and leave the startup type as it was. Messengers, cloud clients, launchers (with no game running) and background helpers are **ticked in advance** in the consent window and get closed; browsers and mouse, lighting and fan software stay unticked. Vendor services that drive the hardware (Fn keys, fans, battery charge limit) are never ticked in advance.

## Przywracanie Debloat / Restoring Debloat

Po wybraniu „Przywróć Debloat” program próbuje cofnąć zapisane zmiany.
Jeśli nie przywróci części aplikacji Appx, wyświetli ich nazwy.
Po zakończeniu wszystkich operacji automatycznych zapisze tę listę
w pliku debloat-appx-manual.json i pokaże jego ścieżkę.
Te aplikacje trzeba zainstalować osobno. Pakiety dla nowych kont
mogą wymagać oryginalnego źródła instalacji.

Restore Debloat attempts to undo the recorded changes. If any Appx
packages still need manual installation, the program lists their names.
Once all automatic steps finish successfully, it saves the list to
debloat-appx-manual.json and displays its path. Reinstall those apps
separately. Packages for new accounts may require the original source.

## Czego nie ma w v20 / What v20 does not include

PL: Wersja 20 odzyskała funkcje v19 opisane w `docs/MIGRATION.txt`; tam też jest lista funkcji centrum inżynierskiego v19 usuniętych świadomie i ich zastępstw. Stare kopie powłoki v19 `taskband_before.reg` i `start2.bin.bak` są przywracane po kontroli. `startlayout_before.xml` (Windows 10) zostaje na dysku: Windows stosuje taki układ tylko do nowych profili.

EN: Version 20 restored the v19 features described in `docs/MIGRATION.txt`, which also lists the v19 Engineering Center features removed on purpose and their replacements. Old v19 shell backups `taskband_before.reg` and `start2.bin.bak` are restored after a check. `startlayout_before.xml` (Windows 10) stays on disk: Windows applies such a layout only to new profiles.

PL: Zaplanowane, jeszcze nie w tej wersji (pozycje B15-* w `docs/AUDIT-CHANGES.json`): menedżer autostartu z wyborem pozycji, zasady przeglądarek (Brave, Chrome, Edge) i CrossDevice, pozostałe usługi z listy audytu, grupowanie svchost jako pozycja eksperymentalna, propozycja wyłączenia nieużywanej funkcji Hyper-V oraz pomiar efektu Debloat przed i po restarcie.

EN: Planned, not in this version yet (items B15-* in `docs/AUDIT-CHANGES.json`): an autostart manager with per-entry choice, browser (Brave, Chrome, Edge) and CrossDevice policies, the remaining services from the audit list, svchost grouping as an experimental item, offering to turn off an unused Hyper-V feature, and a before/after-restart measurement of the Debloat effect.
