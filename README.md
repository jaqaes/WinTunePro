# WinTunePro 20.0.0

**EN:** A free app that analyzes, tunes, debloats and repairs Windows. It shows the planned changes, asks for your consent and records them in a journal, so most of them can be undone later.

**PL:** Darmowy program, który analizuje, optymalizuje, odchudza i naprawia Windows. Pokazuje plan zmian, pyta o zgodę i zapisuje zmiany w dzienniku, więc większość da się później cofnąć.

[English](#english) · [Polski](#polski) · [Download / Pobierz](https://github.com/jaqaes/WinTunePro/releases/latest) · [Report a bug / Zgłoś błąd](https://github.com/jaqaes/WinTunePro/issues)

![WinTunePro 20: Dashboard / Pulpit](screenshot-dashboard.png)

## English

WinTunePro is a desktop application written in PowerShell. No installation is required. Simply extract the ZIP archive and run the application. The interface works without administrator privileges, and Windows requests them through UAC only when an operation requires them. The interface is available in English and Polish, with light and dark themes.

### What it does

| Page | What you get |
| --- | --- |
| **Dashboard, Analysis** | Live readings of the processor, memory, graphics card, disk, network and power. The analysis gives a health score based on startup entries, antivirus protection, a pending restart, the age of the graphics driver and free disk space. |
| **Smart** | You choose a goal (games, work, quiet and battery) or leave it on automatic. The program picks a profile for your hardware and shows its actions before anything is applied. |
| **Optimization** | Ready profiles from Safe to Ultra performance, with sets for laptops, office work, low memory, battery life and privacy. You can untick single actions. After a profile is applied, the program compares processor load and free memory before and after, and offers an undo if the result got worse. |
| **Debloat** | Four levels. Standard only stops services until restart. Maximum and Ultra also change scheduled tasks, registry values and startup entries. Every level above Standard needs a restore point first. Timed Debloat puts services back by itself after 30, 60 or 120 minutes. Store apps are removed only with a separate button. |
| **Power plans** | Switch plans with one click, use ready templates, build your own plan with separate settings for plugged in and battery, import and export `.pow` files. |
| **Game Mode** | Finds installed games from Steam, Epic, GOG and Ubisoft Connect. A game profile sets the process priority and, if you want, the power plan while the game runs, then puts both back. The program can also write ready settings to the config files of Counter-Strike 2, Dota 2, Apex Legends, Fortnite and Minecraft (Java), with a backup. |
| **Benchmark** | Average FPS, 1% low and 0.1% low, compared before and after a change. It reads PresentMon CSV files or runs the official PresentMon, which you download separately. |
| **Measurements** | Response times of public DNS servers, connection stability, delay under load (bufferbloat) and startup programs. After the test you can set the fastest DNS. |
| **Repair, Causes** | Windows Update status and a health check of the Windows image. Renovation looks for common faults (services, Windows Update, proxy and hosts, WMI, print queue, clock, devices) and repairs the ones you tick. Causes lists what probably slows the computer down. |
| **Privacy, Protection** | Switches for Copilot, Recall, ads, telemetry, activity history and suggestions. Two hardening levels that cover, among others, AutoRun, LLMNR, SMBv1, SMB signing and LSA protection. |
| **Other tools** | Hardware specification, Windows boot times and what made them longer, PC maker services, taskbar and Start reset, program list with winget import and export, copies of personal folders. |
| **Rules and extensions** | Rules switch the power plan by program, power source, load, day and hour while the window is open. Extensions are JSON files with your own profiles and checks. They contain no code. |
| **Recovery** | One history of changes with date and state. This is where you undo them. At startup the program also lists profile settings that went back to their old values, for example after a Windows update. |

### How a change works

1. The program reads the current state and shows a plan.
2. Changes stay locked until you turn on **Allow changes for this session** in Settings. The consent lasts until you close the program.
3. You tick what you want to change and confirm, usually by typing `YES`. Maximum and Ultra Debloat also ask for the name of the level.
4. If administrator rights are needed, Windows asks through UAC. The elevated process runs only the plan you approved.
5. The previous state goes to the journal before the change. Afterwards the program reads the setting back and checks the result.
6. You undo changes on the **Recovery** page. If you or another program changed the same setting later, WinTunePro keeps the newer value and reports a conflict.

Clicking a power plan switches it immediately. Use **Restore previous plan** to return to the previous one.

### Getting started

1. Download the ZIP from [Releases](https://github.com/jaqaes/WinTunePro/releases/latest) and compare its SHA-256 with the release description.

   ```powershell
   Get-FileHash .\WinTunePro-*.zip -Algorithm SHA256
   ```

2. Make a copy of important files and create a system restore point.
3. Extract the whole ZIP to a new folder.
4. Run `Start-WinTunePro.bat` and choose Standard or Engineer. Engineer also shows the sources of the readings.
5. Start with Analysis. It only reads and changes nothing.

| File | Purpose |
| --- | --- |
| `Start-WinTunePro.bat` | Opens the program |
| `Recovery-WinTunePro.bat` | Undoes changes when the main window does not start |
| `Test-WinTunePro.bat` | Tests the engine without changing Windows settings |

### Requirements

- Windows 11 (tested) or Windows 10 (not tested)
- Windows PowerShell 5.1, included with both operating systems. PowerShell 7 is not required.
- Administrator privileges for system changes
- Optional PresentMon for FPS measurements and winget for importing and exporting application lists

### Privacy and network

WinTunePro has no telemetry. It accesses the internet only when you initiate network tests, use winget, open external links or perform clock synchronization and Defender definition updates. The bufferbloat test downloads up to 500 MB from `speed.cloudflare.com` and asks for permission first.

The bug report is a ZIP saved on your Desktop. The user name, computer name, serial numbers, and IP and MAC addresses are replaced with placeholders. You decide whether to send it.

### Limitations

- The package is not digitally signed, so Windows or antivirus software may show a warning.
- Windows 10, a declined UAC prompt and power loss during a change have not been tested. The full list is in `docs/TEST-RESULTS.txt` in the package.
- Not everything can be undone, for example cleared Explorer history, documents deleted from the print queue or installed programs. Some removed Store apps have to be installed again from Microsoft Store.
- The Strict level on the Protection page turns on LSA protection. On PCs with UEFI and Secure Boot, the program's undo does not turn it off. Microsoft's "LSA Protected Process Opt-out" tool is needed.
- On computers joined to a domain the program only reads and undoes its own changes.
- SFC and DISM repairs run only in the lab mode inside a Hyper-V virtual machine.
- Fewer background processes do not guarantee higher FPS. Measure before and after.

### License

MIT. The full license is available in the `LICENSE` file included in the package.

---

## Polski

WinTunePro to program okienkowy napisany w PowerShellu. Nie wymaga instalacji. Wystarczy rozpakować archiwum ZIP i uruchomić aplikację. Interfejs działa bez uprawnień administratora, a Windows prosi o nie przez UAC dopiero przy wykonywaniu operacji, która ich wymaga. Program jest dostępny w języku polskim i angielskim, z jasnym i ciemnym motywem.

### Co potrafi

| Strona | Co dostajesz |
| --- | --- |
| **Pulpit, Analiza** | Bieżące odczyty procesora, pamięci, karty graficznej, dysku, sieci i zasilania. Analiza daje ocenę stanu na podstawie autostartu, ochrony antywirusowej, oczekującego restartu, wieku sterownika karty graficznej i wolnego miejsca na dysku. |
| **Smart** | Wybierasz cel (gry, praca, cisza i bateria) albo zostawiasz dobór automatyczny. Program dobiera profil do sprzętu i pokazuje jego zmiany, zanim cokolwiek zastosuje. |
| **Optymalizacja** | Gotowe profile od Bezpiecznego po Ultra wydajność, w tym zestawy dla laptopa, biura, małej ilości pamięci, dłuższej pracy na baterii i prywatności. Pojedyncze zmiany możesz odznaczyć. Po zastosowaniu profilu program porównuje obciążenie procesora i wolną pamięć przed i po, a gdy jest gorzej, proponuje cofnięcie. |
| **Debloat** | Cztery poziomy. Standard tylko zatrzymuje usługi do restartu. Maksymalny i Ultra zmieniają też zadania harmonogramu, rejestr i autostart. Każdy poziom powyżej Standard wymaga najpierw punktu przywracania. Debloat czasowy sam przywraca usługi po 30, 60 lub 120 minutach. Do usuwania aplikacji ze Sklepu służy osobny przycisk. |
| **Plany zasilania** | Zmiana planu jednym kliknięciem, gotowe szablony, kreator własnego planu z osobnymi ustawieniami dla zasilacza i baterii, import i eksport plików `.pow`. |
| **Tryb gry** | Znajduje zainstalowane gry ze Steam, Epic, GOG i Ubisoft Connect. Profil gry ustawia priorytet procesu i, jeśli chcesz, plan zasilania na czas gry, a potem przywraca oba. Program może też wpisać gotowe ustawienia do plików konfiguracyjnych Counter-Strike 2, Dota 2, Apex Legends, Fortnite i Minecraft (Java), z kopią zapasową. |
| **Benchmark** | Średni FPS, 1% low i 0,1% low z porównaniem przed zmianą i po niej. Czyta pliki CSV z PresentMon albo uruchamia oficjalny PresentMon, który pobierasz osobno. |
| **Pomiary** | Czas odpowiedzi publicznych serwerów DNS, stabilność łącza, opóźnienie pod obciążeniem (bufferbloat) i programy w autostarcie. Po teście możesz ustawić najszybszy DNS. |
| **Naprawa, Przyczyny** | Stan Windows Update i kontrola kondycji obrazu Windows. Renowacja szuka typowych usterek (usługi, Windows Update, proxy i hosts, WMI, kolejka wydruku, zegar, urządzenia) i naprawia te, które zaznaczysz. Przyczyny pokazują, co prawdopodobnie spowalnia komputer. |
| **Prywatność, Ochrona** | Przełączniki Copilota, Recall, reklam, telemetrii, historii aktywności i sugestii. Dwa poziomy zabezpieczeń, które obejmują między innymi AutoRun, LLMNR, SMBv1, podpisywanie SMB i ochronę LSA. |
| **Inne narzędzia** | Specyfikacja sprzętu, czas startu Windows i to, co go wydłużyło, usługi producenta komputera, reset paska zadań i menu Start, lista programów z importem i eksportem winget, kopie folderów osobistych. |
| **Reguły i rozszerzenia** | Reguły przełączają plan zasilania według programu, źródła zasilania, obciążenia, dnia i godziny, dopóki okno jest otwarte. Rozszerzenia to pliki JSON z własnymi profilami i kontrolami. Nie zawierają kodu. |
| **Odzyskiwanie** | Jedna historia zmian z datą i stanem. Tutaj je cofasz. Przy starcie program pokazuje też ustawienia profilu, które wróciły do starej wartości, na przykład po aktualizacji Windows. |

### Jak przebiega zmiana

1. Program odczytuje obecny stan i pokazuje plan.
2. Zmiany są zablokowane, dopóki nie włączysz w Ustawieniach **Zezwól na zmiany w tej sesji**. Zgoda obowiązuje do zamknięcia programu.
3. Zaznaczasz, co chcesz zmienić, i potwierdzasz, zwykle wpisując `YES`. Debloat Maksymalny i Ultra proszą dodatkowo o nazwę poziomu.
4. Jeśli potrzebne są uprawnienia administratora, Windows pyta o nie przez UAC. Proces z uprawnieniami wykonuje tylko zatwierdzony plan.
5. Poprzedni stan trafia do dziennika przed zmianą. Po niej program odczytuje ustawienie i sprawdza wynik.
6. Zmiany cofasz na stronie **Odzyskiwanie**. Jeśli to samo ustawienie zmienisz później sam albo zrobi to inny program, WinTunePro zostawia nowszą wartość i zgłasza konflikt.

Kliknięcie planu zasilania aktywuje go natychmiast. Opcja **Przywróć poprzedni plan** pozwala wrócić do wcześniejszych ustawień.

### Pierwsze uruchomienie

1. Pobierz ZIP z [Releases](https://github.com/jaqaes/WinTunePro/releases/latest) i porównaj jego sumę SHA-256 z opisem wydania.

   ```powershell
   Get-FileHash .\WinTunePro-*.zip -Algorithm SHA256
   ```

2. Zrób kopię ważnych plików i utwórz punkt przywracania systemu.
3. Rozpakuj cały ZIP do nowego folderu.
4. Uruchom `Start-WinTunePro.bat` i wybierz Standard albo Inżynier. Inżynier pokazuje też źródła odczytów.
5. Zacznij od Analizy. Tylko odczytuje dane i niczego nie zmienia.

| Plik | Do czego służy |
| --- | --- |
| `Start-WinTunePro.bat` | Otwiera program |
| `Recovery-WinTunePro.bat` | Cofa zmiany, gdy główne okno się nie uruchamia |
| `Test-WinTunePro.bat` | Testuje silnik bez zmiany ustawień Windows |

### Wymagania

- Windows 11 (sprawdzony) albo Windows 10 (niesprawdzony)
- Windows PowerShell 5.1, który jest częścią obu systemów. PowerShell 7 nie jest wymagany.
- Uprawnienia administratora do zmian w systemie
- Opcjonalnie PresentMon do pomiaru FPS oraz winget do instalowania programów z listy i eksportowania takiej listy

### Prywatność i sieć

WinTunePro nie zawiera telemetrii. Korzysta z internetu wyłącznie podczas uruchomionych przez użytkownika testów sieciowych, korzystania z winget, otwierania linków oraz wykonywania dwóch operacji naprawczych związanych z synchronizacją zegara i aktualizacją definicji Defendera. Test bufferbloat pobiera do 500 MB z `speed.cloudflare.com` i wcześniej pyta o zgodę.

Raport do zgłoszenia błędu to ZIP zapisany na Pulpicie. Nazwa użytkownika i komputera, numery seryjne oraz adresy IP i MAC są w nim zastąpione znacznikami. Sam decydujesz, czy go wysłać.

### Ograniczenia

- Paczka nie jest podpisana cyfrowo, więc Windows lub antywirus może pokazać ostrzeżenie.
- Windows 10, odmowa UAC i zanik zasilania w trakcie zmiany nie były sprawdzane. Pełna lista jest w pliku `docs/TEST-RESULTS.txt` w paczce.
- Nie wszystko da się cofnąć, na przykład wyczyszczonej historii Eksploratora, dokumentów usuniętych z kolejki wydruku ani zainstalowanych programów. Część usuniętych aplikacji trzeba zainstalować ponownie z Microsoft Store.
- Poziom Ścisłe na stronie Ochrona włącza ochronę LSA. Na komputerach z UEFI i Secure Boot cofnięcie w programie jej nie wyłączy. Potrzebne jest narzędzie Microsoftu „LSA Protected Process Opt-out”.
- Na komputerach w domenie program tylko czyta i cofa własne zmiany.
- Naprawy SFC i DISM działają tylko w trybie laboratorium na maszynie wirtualnej Hyper-V.
- Mniej procesów w tle nie gwarantuje wyższego FPS. Wykonaj pomiary przed optymalizacją i po niej.

### Licencja

MIT. Pełna treść licencji znajduje się w pliku `LICENSE` dołączonym do paczki.
