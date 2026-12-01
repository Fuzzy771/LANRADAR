# LANRADAR v5 // Live Network & TrueNAS Radar
<img width="1894" height="941" alt="Zrzut ekranu 2026-12-02 001221" src="https://github.com/user-attachments/assets/f5fb20ad-cfab-433b-a8ef-a62f1fcbec26" />

Jednoplikowy skaner sieci lokalnej (LAN) w czasie rzeczywistym z animowanym radarem w przeglądarce oraz automatycznym wykrywaniem usług serwerowych (TrueNAS SCALE, Homelab, Docker).

Działa natywnie na **Windows 10 / 11** bez instalowania Pythona, dodatkowych bibliotek i **bez uprawnień administratora**.

## Funkcje
- **Prawdziwe skanowanie sieci na żywo:** równoległy ping ICMP falami, odczyt aktywnej tablicy sąsiadów, mDNS/Bonjour, NetBIOS oraz UPnP/SSDP.
- **Rozpoznawanie marek sprzętu:** wbudowana baza ponad 230 prefiksów MAC (OUI) z automatycznym dopytywaniem bazy IEEE online i ochroną przed fałszywymi identyfikatorami Samby (`MacPro7,1`).
- **Wykrywanie TrueNAS i usług:** automatycznie rozpoznaje TrueNAS UI, SMB, Jellyfin, Immich, Nextcloud, Homarr, Uptime Kuma, Pi-hole, AdGuard Home, Nginx Proxy Manager, Vaultwarden, Portainer, Grafanę, Prometheusa, qBittorrent, Radarr/Sonarr/Prowlarr, Ollama i inne (w tym zakres portów aplikacji TrueNAS SCALE `30000–30250`) ze śledzeniem przekierowań `301/302`.
- **4 tryby prędkości skanowania:** `Wolny`, `Normalny`, `Szybki`, `Turbo` — przełączane na żywo w trakcie pracy.
- **Czysty widok mapy:** filtr `Tylko znane`, ukrywanie zbędnych urządzeń, własne nazwy zapisywane w przeglądarce i płynne usuwanie urządzeń offline.
- **Wbudowany Live Monitor i Terminal:** podgląd zdarzeń ICMP/ARP/OUI/APP oraz komendy `scan`, `list`, `ping <IP>`, `apps <IP>`, `speed <tryb>`.

## Uruchomienie
1. Rozpakuj archiwum i kliknij dwukrotnie **`LANRADAR.bat`**.
2. Jeśli przy pierwszym uruchomieniu pojawi się ostrzeżenie **Windows SmartScreen** (plik nie ma płatnego podpisu cyfrowego), kliknij **Więcej informacji → Uruchom mimo to**.
3. Przeglądarka automatycznie otworzy panel radaru pod lokalnym adresem `http://127.0.0.1:8080`.
4. Zamknięcie czarnego okna konsoli zatrzymuje lokalny serwer.

## Wskazówka dla smartfonów (losowy MAC)
Nowoczesne systemy Android i iOS domyślnie używają losowego adresu MAC w sieciach Wi-Fi, co ukrywa markę producenta. Aby radar wyświetlał prawdziwą markę telefonu, wyłącz opcję *Losowy / Prywatny adres MAC* wyłącznie dla swojej domowej sieci Wi-Fi.
