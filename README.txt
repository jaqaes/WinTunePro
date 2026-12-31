WinTunePro 20.0.0

ULTIMATE Edition. Zobacz docs/ULTIMATE.md (funkcje wersji 20), docs/EXTENSIONS.md oraz docs/TEST-RESULTS.txt.

!!! UWAGA !!!
- Przed użyciem sprawdź ograniczenia opisane w docs/TEST-RESULTS.txt.
- Program NIE jest podpisany cyfrowo (brak podpisu Authenticode).
  Windows lub antywirus może pokazać ostrzeżenie.
- PRZED UŻYCIEM utwórz punkt przywracania systemu:
  Start → „Utwórz punkt przywracania” → Utwórz.
- Wymagany Windows PowerShell 5.1 (jest w Windows 10 i 11).
- Testy automatyczne przeszły 15.12.2026 na Windows 11 Pro (kompilacja 26300) na koncie standardowym. Debloat Ultra uruchomiony jako administrator doszedł wtedy do końca bez błędów. Windows 10 nie był sprawdzany. Szczegóły i zmiany po tych testach: docs/TEST-RESULTS.txt.
  PowerShell 7 nie jest obsługiwany jako host okna.
- Zgłaszanie błędów: https://github.com/jaqaes/WinTunePro/issues

!!! WARNING !!!
- See docs/TEST-RESULTS.txt for testing limitations.
- The program is NOT digitally signed (no Authenticode signature).
  Windows or antivirus software may show a warning.
- BEFORE USE, create a system restore point:
  Start → "Create a restore point" → Create.
- Requires Windows PowerShell 5.1 (included in Windows 10 and 11). PowerShell 7 is not supported as the window host.
- The automated tests passed on 15 December 2026 on Windows 11 Pro (build 26300) under a standard account. Ultra Debloat, run as administrator, finished without errors that day. Windows 10 was not tested. Details and later changes: docs/TEST-RESULTS.txt.
- Report bugs: https://github.com/jaqaes/WinTunePro/issues

PL

Rozpakuj cały ZIP do osobnego folderu i uruchom Start-WinTunePro.bat.
Enter prowadzi do wyboru trybu, Esc pomija animację. Inżynier otwiera
zaawansowane strony okna. Konsoli v19 (Centrum) już nie ma.
Zmiany systemu wymagają zaznaczenia „Zezwól na zmiany w tej sesji”
w Ustawieniach; zgoda nie jest zapamiętywana między uruchomieniami.
Wyjątek: plan zasilania zmienia się od razu po kliknięciu jego nazwy,
jak w v19; Przywróć wraca do planu sprzed ostatniej zmiany.

Pulpit pokazuje bieżące odczyty sprzętu, a wynik zdrowia pozostaje
wynikiem ostatniej analizy; chwilowe obciążenie CPU i RAM nie zmienia
wyniku. Odzyskiwanie pokazuje historię wszystkich zmian z datą, otwarte
wpisy na górze. Prawy przycisk na tekście kopiuje go albo otwiera
podaną ścieżkę. Na osi czasu wybierz etap „przed” lub „po”,
włącz zapis i zbierz po pięć próbek. Do obu serii użyj tego samego
obciążenia. Tryb gry zapisuje próbki lokalnie jako CSV.

Przed zmianami WinTunePro pokazuje plan i prosi o zgodę. Operacje
dotyczące całego komputera mogą wymagać zgody UAC. Na koncie standardowym
dane innego administratora pozwalają wykonać operacje systemowe.
Operacje profilu mają osobne ograniczenia uprawnień.

W Debloat czasowym wybierasz usługi i okres 30, 60 lub 120 minut.
Usługi zostają zatrzymane i dostają start ręczny (nie są wyłączane),
więc Windows może je uruchomić, gdy będą potrzebne. Przywrócenie
zaplanowane jest także po zamknięciu programu. Przycisk
„Cofnij Debloat czasowy” pozwala zakończyć sesję wcześniej.

Debloat Maksymalny i Ultra ustawiają usługi z listy (np. DiagTrack,
MapsBroker, RetailDemo) na typ startu „wyłączony”: nic ich nie uruchomi
do kliknięcia „Przywróć Debloat”. Pozostałe usługi oraz Agresywny stały
i Debloat czasowy ustawiają „ręczny”. Standard i Agresywny „do restartu”
tylko zatrzymują usługi, bez zmiany typu startu. Komunikatory, chmura,
launchery i programy w tle są w oknie zgody zaznaczone z góry (możesz
je odznaczyć); usługi sterujące sprzętem (Fn, wentylatory, bateria)
nigdy nie są zaznaczone z góry.

Po wybraniu „Przywróć Debloat” program próbuje cofnąć zapisane zmiany.
Jeśli nie przywróci części aplikacji Appx, wyświetli ich nazwy.
Po zakończeniu wszystkich operacji automatycznych zapisze tę listę
w pliku debloat-appx-manual.json i pokaże jego ścieżkę.
Te aplikacje trzeba zainstalować osobno. Pakiety dla nowych kont
mogą wymagać oryginalnego źródła instalacji.

Narzędzia Windows mają limity czasu: powercfg 60 s, winget 10 min,
DISM i SFC 30 min. Po limicie WinTunePro zatrzymuje narzędzie i pokazuje
błąd. Okno można zamknąć także wtedy, gdy operacja się zawiesiła.

TESTING.txt opisuje testy. docs/AUDIT-CHANGES.json zawiera trwałe
identyfikatory zmian, ścieżki, testy i stan realizacji. docs/RELEASE.txt
podaje zakres odbioru.

EN

Extract the entire ZIP to a new folder and run Start-WinTunePro.bat.
Enter opens the mode selection and Escape skips the intro. Engineer
opens the advanced pages of the window; the v19 console is gone.
System changes need "Allow changes for this session" in Settings,
which is not remembered. The exception is the power plan: clicking a
plan switches to it at once, as in v19, and Restore returns to the plan
before the last change. Live measurements and the health score
have their own timestamps; momentary CPU and RAM load does not change
the score. Recovery lists every change with its date, open ones first.
Right-click any text to copy it or open the path it names. For a
timeline comparison, enable saving
and collect five before and five after readings under the same load.
Timed Debloat stops selected services and sets them to manual start
(they are not disabled), so Windows can still start them when needed.
It can be undone early. Maximum and Ultra Debloat set the listed
services (for example DiagTrack, MapsBroker, RetailDemo) to Disabled
until Restore Debloat; messengers, cloud clients, launchers and
background helpers start ticked in the consent window, hardware
services never. Windows tools have time limits: powercfg 60 s,
winget 10 min, DISM and SFC 30 min; after that the tool is ended and
an error is shown.

Restore Debloat attempts to undo the recorded changes. If any Appx
packages still need manual installation, the program lists their names.
Once all automatic steps finish successfully, it saves the list to
debloat-appx-manual.json and displays its path. Reinstall those apps
separately. Packages for new accounts may require the original source.

The launchers use Windows PowerShell 5.1. Organizational policy can
block script execution. This release is not digitally signed.
