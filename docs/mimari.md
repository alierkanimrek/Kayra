# Kayra OS Mimarisi

Bu belge Kayra OS'in çalışma zamanı katmanlarını ve kaynak ağacındaki
karşılıklarını özetler. Güncelleme/dağıtım sorunları ve çözüm planı için
`docs/dagitim-analizi.md` dosyasına bakın.

## Genel bakış

```text
UEFI/BIOS -> GRUB -> Linux + dracut -> runit
                                        |
                                        +-- stage 1 (core-services)
                                        |     `- 07-first-run-actions.sh
                                        |
                                        +-- stage 2 (servisler)
                                              |- dbus, NetworkManager, polkitd, ...
                                              |- kayra-*-services (job socket'leri)
                                              `- greetd (ReGreet)
                                                    `- Sway
                                                         |- Waybar
                                                         |- Fuzzel
                                                         `- kayra-* kullanıcı betikleri
```

- Taban: Void Linux (glibc, x86_64), runit init.
- Masaüstü: Sway + Waybar + Fuzzel + SwayNotificationCenter.
- Oturum: `greetd`/ReGreet `_greeter` kullanıcısıyla Sway'i başlatır;
  kullanıcı oturumu `usr/share/wayland-sessions/kayra.desktop` üzerinden
  `kayra-session` ile açılır. `kayra-session`, kullanıcı ayarlarını
  `kayra-migrate-user-config.sh` (`schema=N`) ile sürümlü olarak taşır.

## Kaynak ağacı

| Yol | Görev |
|---|---|
| `kayra-os/rootfs/` | ISO'ya eklenen overlay (betik, kütüphane, servis, yapılandırma, tema) |
| `kayra-os/packages.txt` | ISO paket listesi (depolar, temel sistem, masaüstü, uygulamalar) |
| `packaging/xbps/` | Kayra xbps-src şablonları (tema, font, artwork) |
| `utils/kayra-deploy` | Geliştirici aracı: overlay'i canlı sisteme kopyalar |
| `utils/kayra-xbps-build.sh` | Kayra paketlerini `kayra-builder` ile derler |
| `.github/workflows/build-iso.yml` | void-mklive ile ISO derleme |
| `tests/` | Kritik kütüphanelerin bats testleri |
| `docs/` | Mimari ve dağıtım belgeleri |

## Katmanlar

### 1. Kullanıcı betikleri

`kayra-os/rootfs/usr/bin/kayra-*` altındadır ve oturum açan kullanıcı
olarak çalışır. Menüler, Waybar modülleri, bildirimler ve ayarlar buradadır.
Kurallar:

- Kütüphaneleri `/usr/lib/kayra/` altından source eder.
- Log `klog.sh`, bildirim `notify.sh`, çeviri `i18n.sh` ile yapılır.
- Waybar/Fuzzel/SwayNC ikonları Symbols Nerd Font Mono (MDI) kod noktalarıdır.
- Sürekli döngüler `single-instance.sh` ile korunur.

### 2. Kütüphaneler

`kayra-os/rootfs/usr/lib/kayra/` altındaki 39 kütüphane ortak API
sağlar. Başlıca olanlar:

| Kütüphane | Sorumluluk |
|---|---|
| `settings-conf.sh` | Kullanıcı ayarları ve sistem varsayılanları/override dosyaları |
| `i18n.sh` | Dil dosyasını seçer, `{KEY}` yer tutucularını doldurur |
| `klog.sh` / `notify.sh` | Günlük ve masaüstü bildirimi |
| `kayra-lib.sh` | Menü genişliği/kapatma gibi ortak UI yardımcıları |
| `single-instance.sh` | Sürekli döngüler için tek örnek kilidi |
| `socat-link.sh` | Servis IPC çerçevesi: socket, `flock`, NDJSON zarfı |
| `sv-lib.sh` | runit servis durumu + ortak run/handler iskeleti |
| `*-client.sh` | İlgili servisin job socket istemcisi |
| `device-inventory.sh`, `lkddb.sh` | Donanım envanteri ve sürücü bilgisi |

API ve dönüş kodlarının tek kaynağı kütüphane başlıklarıdır.

### 3. Servisler

İki parçadan oluşur:

- `kayra-os/rootfs/etc/sv/<servis>/run` (+ `log/run`): runit denetim betiği.
- `kayra-os/rootfs/usr/libexec/<servis>/`: gerçek işi yapan handler ve
  yardımcılar.

Mevcut Kayra servisleri: system, system-logs, group, power, power-monitor,
device, locale, time, trim, package, keyboard, health-sampler ve health.
Servisler root olarak çalışır; masaüstü ortamına, `$HOME`'a, DBus'a veya
polkit'e güvenmez.

IPC deseni:

```text
kullanıcı betiği -> *-client.sh -> /run/<servis>/<ad>.sock
                                      |
                                      +-- socat-link.sh (flock + NDJSON)
                                            `- handler.sh -> iş -> res/evt
```

- Socket ve kilitler `/run/<servis>/` altındadır; `/tmp` kullanılmaz.
- Yetkilendirme socket izinleriyle yapılır (`root:kayra-admin`, 0660);
  `owner` alanı yetki kanıtı değildir.
- Her bağlantı bir iş olarak `flock` ile serileştirilir; PID dosyası yoktur.

### 4. Yapılandırma ve veri

| Yol | İçerik |
|---|---|
| `/etc/default/kayra.conf` | Paketle gelen sistem varsayılanları (güncellemede değişir) |
| `/etc/kayra/kayra.conf` | Yönetici override'ları (güncellemede korunur) |
| `~/.config/kayra/settings.conf` | Kullanıcı ayarları (`lang`, `locale`, ...) |
| `~/.cache/kayra/` | Kullanıcıya ait üretilmiş veri (envanter, LKDDb, NVIDIA listesi) |
| `/var/cache/kayra/` | Servislerin ürettiği sistem verisi |
| `/run/<servis>/` | Socket, kilit, olay akışı ve durum dosyaları |
| `/var/lib/kayra-firstboot-done` | İlk açılış tamamlandı işareti |

İlk açılışta `etc/runit/core-services/07-first-run-actions.sh` çalışır:
servisleri `enabled_services` listesinden etkinleştirir, pipewire/cups-pdf
yapılandırmasını uygular, grup ve donanım düzeltmelerini çalıştırır. Tüm
adımlar başarılı olmadan işaret dosyası yazılmaz; başarısız adımlar sonraki
açılışta yeniden denenir.

## Paketleme ve ISO

- ISO, `void-mklive` ile üretilir. `kayra-os/rootfs/` şu an `-I` ile ham
  overlay olarak eklenir; ayrıca Kayra `.xbps` paketleri yerel bir depodan
  kurulur.
- Mevcut `kayra-*` paketleri yalnızca tema, font ve artwork'tir. Kayra
  betikleri/servisleri henüz paketlenmez; bu yüzden kurulu sistemlerde
  `xbps-install -Su` onları güncellemez.
- Hedef mimari: `/usr` altına taşınmış `kayra-base` ve `kayra-desktop` meta
  paketi, imzalı xbps deposu ve paket INSTALL/REMOVE betikleri. Ayrıntı ve
  sıralama `docs/dagitim-analizi.md` dosyasındadır.

## Genişletme noktaları

- Sağlık kontrolü: `kayra-doctor` (salt okunur; kimlik, servisler, builder,
  sistem dosyaları ve izinler).
- Yeni kullanıcı komutu: `usr/bin/kayra-<ad>` + `kayra-deploy scripts`.
- Yeni kütüphane: `usr/lib/kayra/<ad>.sh` (başlık + bats testi).
- Yeni servis: `etc/sv/<ad>/run`, `usr/libexec/<ad>/handler.sh`,
  `socat-link.sh` kullanımı ve `etc/default/kayra.conf` içindeki
  `enabled_services` girdisi.
- Yeni paket: `packaging/xbps/<ad>/template`, `packages.txt` ve gerekiyorsa
  `protected-packages.txt`.
- Donanıma özel düzeltme: ilgili donanımı tespit eden idempotent bir root
  yardımcısı; ilk açılışta `run_helper` ile çağrılır (ör.
  `kayra-rtw88-fixup.sh`).
