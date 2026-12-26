# Karb

[English](README.md) · Polski

Darmowe centrum sterowania w notchu MacBooka, z otwartym kodem. *Karb* to po polsku wcięcie, czyli właśnie notch.
Bez konta, bez wersji próbnej, bez śledzenia. Wymaga macOS 14 lub nowszego. Na Macach bez notcha Karb rysuje własny.

**[Pobierz Karb.dmg](https://github.com/MARFIK1/Karb/releases/latest/download/Karb.dmg)** · [Co nowego](https://github.com/MARFIK1/Karb/releases)

![Pulpit](docs/pl/dashboard.png)

## Instalacja

1. Otwórz `Karb.dmg` i przeciągnij Karba do Aplikacji.
2. Otwórz Karba. Za pierwszym razem macOS go zablokuje, bo aplikacja nie jest poświadczona przez Apple.
3. Wejdź w Ustawienia systemowe → Prywatność i ochrona, przewiń w dół i kliknij **Otwórz mimo to**.

**[Zobacz każdy krok na obrazkach](docs/pl/install.md)**

Najedź kursorem na notch, aby go otworzyć. Ustawienia i zamykanie Karba znajdziesz pod prawym przyciskiem na notchu albo pod jego ikoną na pasku menu: to mały prostokąt z grubszym paskiem u góry.

**Nowe wersje** to jedno kliknięcie: Ustawienia → Ogólne → **Sprawdź teraz**, a potem **Aktualizuj**. Karb sam pobierze nową wersję, uruchomi się ponownie
i zachowa Twoje ustawienia. Wersja 0.4 i starsze jeszcze tego nie potrafią, więc najnowszą [zainstaluj ręcznie](docs/pl/install.md#na-później-nowsza-wersja) ten ostatni raz.

## Ułóż po swojemu

![Dostosowywanie otwartego notcha](docs/pl/customize.png)

- **Pierwsze uruchomienie:** wybierz język, polski lub angielski, a potem zestaw (Muzyka, Praca i nauka albo Minimalny), a Karb pokaże tylko jego moduły. Reszta czeka pod „…”
  w otwartym notchu. Potem wybierz do ośmiu aplikacji; najczęściej używane są już zaznaczone. Ten wybór wraca w Ustawienia → Ogólne → Zestawy startowe.
- **Wyspa:** Ustawienia → Zamknięta wyspa. Wybierz gotowy układ albo przeciągnij okładkę, tytuł, przyciski, postęp, zegar, datę, baterię, pogodę, CPU lub
  najbliższe wydarzenie na lewo, na prawo albo pod kamerę. Osobny układ jest dla muzyki, a osobny na pozostały czas.
- **Otwarty notch:** kliknij ikonę suwaków. Przeciągaj kafelki i ikony modułów, zmieniaj je, dodawaj i usuwaj.

<img src="docs/pl/island.png" width="480" alt="Układanie wyspy">

- **Tylko muzyka:** Karb pokazuje Spotify, Apple Music i YouTube Music, i nic innego, co gra. YouTube Music jest wyłączone, dopóki
  nie włączysz go w Ustawienia → Muzyka, bo macOS pyta wtedy o zgodę. Działa w Safari, Chrome, Brave, Edge i
  innych przeglądarkach opartych na Chromium, ale nie w Firefoksie.

Wyspa sama mówi też, co się dzieje:

<img src="docs/pl/live.png" width="780" alt="Cztery powiadomienia na wyspie: pobiera się plik, czas minął, bateria się ładuje i zaraz zacznie się rozmowa wideo">

- **Pobieranie:** gdy przeglądarka pobiera plik, na wyspie domyka się kółko, a na końcu pojawia się ptaszek. W otwartym notchu jest wtedy
  **Otwórz** i **Pokaż w Finderze**, a w trakcie pobierania **Anuluj**. Sprawdzone z Brave. Wyłączysz to w Ustawienia → Zamknięta wyspa.
- **Minutnik:** kliknij **Minutnik** na pulpicie i wybierz czas. Wyspa odlicza, a gdy czas minie, dzwonek dzwoni najwyżej pół minuty
  albo do chwili, gdy najedziesz na wyspę. Z opcją **Potem uśpij** Mac zamiast tego zasypia, co przydaje się przy muzyce wieczorem.
- **Bateria:** po podłączeniu ładowarki wyspa mówi, kiedy Mac będzie naładowany. Ostrzega przy 20% i 10%, a potem mały czerwony znak zostaje, dopóki nie podłączysz ładowarki.
  Słuchawki po połączeniu pokazują, ile im zostało, jeśli podają to Macowi. Każdą z tych rzeczy wyłączysz w Ustawienia → Zamknięta wyspa.
- **Rozmowy wideo:** dwie minuty przed rozmową z Twojego kalendarza wyspa pokazuje jej nazwę i przycisk **Dołącz**, który zostaje jeszcze pięć minut po rozpoczęciu.
  Znajduje linki do Zooma, Google Meet, Microsoft Teams, Webex, Whereby i FaceTime. Karb widzi to, co aplikacja Kalendarz na Twoim Macu, i potrzebuje do niej dostępu.
- **Nie przeszkadza:** ⌃⌥H chowa wyspę i ją przywraca. Wyspa znika też sama podczas filmu na pełnym ekranie i kurczy się do paska menu, gdy pod nią jest okno, na przykład przeglądarka z kartami.
- **Zjechany kursor:** gdy kursor przypadkiem opuści otwarty notch, wróć w ciągu pół minuty, a wszystko będzie tak, jak było. Wpisany tekst czeka 10 minut.
- **Język:** Karb zaczyna w języku Twojego Maca, po polsku lub po angielsku. Ustawienia → Ogólne → Język zmienia go od razu i tylko w Karbie.
- **Wielkość tekstu:** Ustawienia → Wygląd powiększa wszystko na wyspie i rozjaśnia szarości.
- **Klawiatura:** skrót otwierający notch ustawisz w Ustawienia → Skróty klawiszowe. W otwartym notchu strzałki przesuwają ramkę, Return uruchamia to, co jest w ramce, a Esc zamyka.
- **Mniej ruchu:** gdy w Ustawieniach systemowych włączysz ograniczenie ruchu, notch pojawia się i znika łagodnie, zamiast rosnąć.
- **Cofanie:** ostatnie 20 zmian układu możesz cofnąć w otwartym notchu albo przez ⌘Z w Ustawieniach.
- **Kolory:** w Ustawienia → Wygląd są gotowe kolory i ramka wokół notcha: żadna, w tym samym kolorze, w kolorze okładki piosenki
  albo w Twoim własnym.
- **Profile, skróty, akcje po upuszczeniu pliku** i inne rzeczy są w Ustawieniach. Każda część ma przycisk, który przywraca ustawienia domyślne, i to też można cofnąć.

## Co potrafi

| Obszar | Funkcje |
| --- | --- |
| Pulpit | Od jednego do pięciu kafelków w profilu, profile zmieniające się o wybranej porze, aplikacje z Docka, których używasz najczęściej (albo Twój własny wybór), wybrane przez Ciebie szybkie akcje (słuchawki, AirDrop, zrzut ekranu, Pobrane, tryb ciemny, blokada usypiania, wyciszenie, minutnik, Bluetooth), Skróty, lusterko |
| Multimedia | Spotify, Apple Music i YouTube Music: tytuł, przewijanie, sterowanie, okładki, teksty piosenek z LRCLIB; karta z muzyką na ekranie blokady, a po włączeniu także z tekstem piosenki |
| Planowanie | Kalendarz z wyszukiwaniem, przycisk Dołącz przed rozmowami wideo, zadania z koszem i synchronizacją z Przypomnieniami, notatki, Pomodoro, oś dnia |
| Zdrowie | Czas przed ekranem według aplikacji i kategorii, przerwy, woda, oddech, rozciąganie, przerwy dla oczu 20-20-20 |
| Tłumacz | Przez Apple, Ollama lub OpenAI |
| Narzędzia dla programistów (na początku wyłączone) | Sesje Claude Code z przyciskami zgody i odmowy, przeglądy kodu z GitHuba i GitLaba |
| Pliki | Pobieranie na wyspie, półka i akcje po upuszczeniu pliku: AirDrop, spakuj, rozpakuj, konwertuj, kopiuj, przenieś, iCloud Drive, otwórz, kosz |
| Okna | Przeciągnij okno do góry ekranu i upuść je na jednym z 15 układów |
| System | Procesor, pamięć, dysk, sieć, bateria, urządzenia Bluetooth z poziomem baterii, powiadomienia o głośności i jasności |

Każdy moduł możesz ukryć albo przeciągnąć w inne miejsce, a większość otwiera się też we własnym oknie.

## Czego jeszcze nie ma

- Innych serwisów z muzyką
- Sesji Cursor
- Bitbucket i Jira
- Odpowiadania na powiadomienia
- Zmiany profilu razem z trybem skupienia w macOS
- Innych języków

## Uprawnienia i prywatność

Wszystko jest dobrowolne. Karb pyta o zgodę dopiero wtedy, gdy włączysz daną funkcję.

| Uprawnienie | Do czego służy |
| --- | --- |
| Dostępność | Układanie okien, powiadomienia |
| Automatyzacja | Spotify, Apple Music, karty YouTube Music w przeglądarce, przełączanie trybu ciemnego |
| Kalendarz, Przypomnienia | Wydarzenia, synchronizacja zadań |
| Bluetooth | Łączenie i rozłączanie urządzeń, poziom baterii |
| Kamera, Lokalizacja | Lusterko, pogoda w okolicy |

Dane są w `~/Library/Application Support/Karb`, a klucze dostępu w Pęku kluczy. Aby wybrać pierwsze aplikacje na pulpit, Karb zagląda do Twojego Docka i
sprawdza, przez ile dni według macOS były używane; to zostaje na Twoim Macu. O tym, ile
pliku już się pobrało, przeglądarki mówią systemowi macOS i stamtąd Karb to wie. Nie zagląda do folderu Pobrane i nie zapisuje żadnej listy. Karb łączy się z internetem tylko po:
pogodę (Open-Meteo), teksty piosenek, jeśli je włączysz (LRCLIB dostaje tytuł, wykonawcę, album i długość piosenki), okładki (Spotify dostaje numer utworu, Apple tytuł i wykonawcę, każdy tylko dla swojego odtwarzacza), YouTube Music, jeśli je włączysz (YouTube dostaje numer piosenki, aby podać jej tytuł i okładkę), przeglądy kodu,
tłumaczenia z wybranego przez Ciebie serwera oraz do GitHuba, gdy klikniesz **Sprawdź teraz**, albo raz dziennie, gdy włączone jest **Informuj o nowych wersjach** (domyślnie wyłączone). Pyta tylko o to,
jaka wersja jest najnowsza, a pobiera ją dopiero po kliknięciu **Aktualizuj**.

Karb ma własny podpis, a nie płatny podpis Apple. Dlatego macOS blokuje pierwsze uruchomienie, ale też dlatego Twoje zgody zostają po
aktualizacji: Karb instaluje tylko wersję z tym samym podpisem. Gdyby układy okien mimo to przestały działać, kliknij **Napraw** w Ustawienia → Pliki i okna.

## Dla programistów

Budowanie ze źródeł, opis kodu i szczegóły techniczne są w [angielskiej wersji tej strony](README.md#build-from-source).

## Licencja

MIT
