# Kayra OS — ISO Dağıtımı ve Güncelleme Analizi

> Bu belge başka bir yapay zeka modeline/katkıcıya bağlam aktarmak için hazırlanmıştır.

## Proje bağlamı

- Void Linux (glibc, x86_64) tabanlı, Sway + Waybar + Fuzzel masaüstü, runit init.
- Kaynak ağacı: `kayra-os/rootfs/` (overlay), `kayra-os/packages.txt` (ISO paket listesi),
  `packaging/xbps/` (tema/font/artwork xbps-src şablonları), `utils/` (geliştirici araçları:
  `kayra-deploy`, `kayra-xbps-build.sh`), `.github/workflows/build-iso.yml` (void-mklive ile ISO).
- ~127 kullanıcı betiği (`/usr/local/bin/kayra-*`), 39 kütüphane (`/usr/local/lib/kayra/`),
  15 runit servisi (`/etc/sv/kayra-*`, `/usr/local/libexec/kayra-*`).
- İlk açılış kurulumu: `etc/runit/core-services/07-first-run-actions.sh`.
- Geliştirici kuralları: `.opencode/agents/kayra_dev.md`.

---

## 1. Kurulu sistemleri güncelleme mekanizması yok (ana ihtiyaç)

**Durum tespiti**
- `kayra-os/rootfs/` ISO'ya `mklive -I` ile ham kopyalanıyor; dosyalar hiçbir pakete ait değil.
- `xbps-install -Su` bu dosyaları güncellemez; xbps onlardan habersiz.
- `utils/kayra-deploy` yalnızca geliştirici aracı (repo klonu + sudo gerektirir, sisteme kurulmaz).

**Soruna yol açan**
- Geliştirme akışı "repo → canlı sisteme kopyala" mantığıyla kurulmuş; paketleme sadece tema/font/artwork için yapılmış.

**Çözüm önerileri — karşılaştırma**

| Kriter | A) İmzalı Kayra xbps deposu + rootfs'in paketlenmesi | B) Git tabanlı güncelleyici (`kayra-update`: git pull + deploy) | C) Yeni ISO ile yeniden kurulum / A-B imaj |
|---|---|---|---|
| Kullanıcı kolaylığı | Çok yüksek (`xbps-install -Su`, mevcut güncelleme menüsü) | Orta (ayrı araç/ayrı akış) | Düşük (yeniden kurulum) |
| Void ile uyum | Doğal | Paket yöneticisini atlar, dosya çakışması riski | Void'de A/B altyapısı yok |
| Geri alma / sürümleme | `xbps-install -f pkg-<eski>`, `xbps-pkgdb` | git checkout ile, kırılgan | İmaj bazlı iyi |
| Bağımlılık yönetimi | `depends=` ile otomatik | Yok, `packages.txt` elle senkron | İmajda sabit |
| Güvenlik | İmzalı repodata | Git/HTTPS güveni, root betik | İmza ayrıca gerekir |
| İş yükü | Orta (şablon, CI, imza anahtarı) | Düşük | Çok yüksek |

**Seçilen çözüm: A — Kendi imzalı xbps deposu**

1. **Paket ayrımı**
   - `kayra-base`: `/usr/local/bin`, `lib`, `libexec`, `share/kayra`, `etc/sv`, polkit, greetd, plymouth, grub teması, `os-release`.
   - `kayra-desktop`: meta paket; `depends=` = `packages.txt` içeriği.
   - Mevcut `kayra-gtk-theme`, `kayra-gtk-theme-light`, `kayra-nerd-font`, `kayra-artwork` korunur.
2. **Konum:** Paketlenen dosyalar `/usr/local` yerine `/usr` altına taşınmalı (`/usr/bin/kayra-*`, `/usr/lib/kayra`, `/usr/libexec/kayra-*`); `/usr/local` yöneticiye aittir. Ayrı bir migrasyon işi olarak planlanabilir.
3. **Yapılandırma koruması:** `/etc/kayra/kayra.conf` vb. `conf_files=` ile işaretlenmeli; kullanıcı değişiklikleri ezilmez.
4. **INSTALL/REMOVE betikleri:** Servis etkinleştirme, grup oluşturma, cups-pdf ve pipewire ayarları buraya taşınır; `07-first-run-actions.sh` büyük ölçüde gereksizleşir. Betikler idempotent ve sürüm farkına göre migrasyon yapabilir olmalı.
5. **Yayın:** CI'da `xbps-src` ile derle → `xbps-rindex -a` → `xbps-rindex --sign`; GitHub Pages veya Releases üzerinden sun (ör. `https://repo.kayraos.org/current`).
6. **Depo tanımı:** `kayra-repo` paketi `/etc/xbps.d/10-kayra.conf` (`repository=...`) kurar; açık anahtar ISO'ya gömülür, ilk güncellemede onay sorusu çıkmaz.
7. **Kullanıcı ayarları:** `~/.config` değişiklikleri `skel` ile yalnızca yeni kullanıcılara gider. `kayra-deploy migrate` mantığı, oturum açılışında çalışan sürüm numaralı bir migrasyon betiğine dönüştürülmeli (`settings.conf` içinde `schema=N`).
8. **ISO:** rootfs kopyalamak yerine `-p "kayra-desktop"` ile paketleri kurar; ISO ve güncelleme aynı kaynaktan beslenir.

---

## 2. Paket deposu yok; Kayra paketleri kurulu sistemde güncellenemiyor

**Durum tespiti:** `packaging/xbps/README.md` "There is no package repository" diyor; `.xbps` dosyaları sadece `kayra-packages` Release'ine yükleniyor.

**Soruna yol açan:** Paketler yalnızca ISO üretimi için düşünülmüş; kurulu sistemde depo tanımı yok, `kayra-*` paketleri güncellenemez veya yeniden kurulamaz.

**Çözüm önerileri:** Madde 1'deki imzalı depo. (İmzasız HTTPS depo alternatif ama önerilmez.)

---

## 3. Kurulum yolu belirsiz (void-installer)

**Durum tespiti:** ISO standart `void-installer` içeriyor. "Network" kaynağı seçilirse Void deposundan saf Void kurulur; Kayra overlay'i ve `kayra-*` paketleri gelmez.

**Soruna yol açan:** Kayra'ya özel kurulum yolu tanımlanmamış.

**Çözüm önerileri:**
- Installer'ı yamalayıp yalnızca "Local" kaynağı bırakmak veya Network kurulumuna Kayra deposu + `kayra-desktop` eklemek.
- Ya da kendi kurulum sihirbazını yazmak.
- Madde 1 çözülünce sorun büyük ölçüde kolaylaşır.

---

## 4. İlk açılış betiğinde (`07-first-run-actions.sh`) hatalar

**Durum tespiti**
- `kayra-health-sampler`, `kayra-health-services`, `kayra-keyboard-services` hiç etkinleştirilmiyor; ancak `etc/default/kayra.conf` içindeki `protected_services` listesinde yer alıyorlar (sistem bunların çalıştığını varsayıyor).
- Void servisleri için `ln -s` satırlarında varlık kontrolü yok.
- Hata kontrolü yok; bir adım başarısız olsa da marker yazılıyor, sistem yarım ayarlı kalabiliyor.
- Tüm işler stage 1'de (core-services) çalışıyor.

**Soruna yol açan:** Servis eklendikçe betiğe elle satır ekleniyor; merkezi bir servis listesi yok.

**Çözüm önerileri:**
- Tek bir servis listesi (ör. `kayra.conf` içinde `enabled_services`) ve döngüyle etkinleştirme.
- Her adımı idempotent yapmak; marker'ı yalnızca tüm adımlar başarılıysa yazmak.
- Uzun vadede bu işleri paket INSTALL betiklerine taşımak (Madde 1).

---

## 5. CI workflow'u yayına hazır değil (`.github/workflows/build-iso.yml`)

**Durum tespiti**
- "Apply Kayra OS customizations" adımında `chown -R root:root` `sudo` olmadan çalışıyor; runner root olmadığı için büyük olasılıkla başarısız olur.
- Çıktı yalnızca 90 gün sonra silinen artifact; Release, sürüm etiketi, SHA256 ve imza yok.
- `void-mklive` master'dan, `xbps-static` "latest"ten alınıyor; derlemeler tekrar üretilebilir değil.
- Sadece `workflow_dispatch`; lint veya açılış testi yok.

**Soruna yol açan:** Workflow kişisel kullanım için yazılmış.

**Çözüm önerileri:**
- `sudo chown` kullanmak.
- Tag push ile tetiklenen release job'u: ISO + `sha256sum` + `.sig` dosyalarını Release'e yüklemek.
- mklive commit'ini ve xbps-static sürümünü sabitlemek.
- `shellcheck` ve `bash -n` kontrolleri; QEMU ile açılış (smoke) testi.

---

## 6. Geliştiriciye/donanıma özel ayarlar dağıtımda

**Durum tespiti**
- `etc/modprobe.d/rtw88.conf` belirli bir Realtek Wi-Fi kartı için ASPM/LPS kapatıyor (herkese uygulanıyor).
- `packages.txt` içinde `virtualbox-ose-guest`, `virtualbox-ose-guest-dkms`, `linux-headers`, `base-devel`, `spice-vdagent` herkese kuruluyor; kurulum ağırlaşıyor.
- `REPO_SLUG` ve `distfiles` adresleri kişisel GitHub hesabına (`alierkanimrek/Kayra`) sabit.

**Soruna yol açan:** Geliştirme makinesi ayarları ile dağıtım ayarları karışmış.

**Çözüm önerileri:**
- VM araçlarını ayrı `kayra-vm-guest` paketine almak; yalnızca VM tespit edilince veya istenince kurmak.
- Donanıma özel düzeltmeleri `kayra-hardware-inspector` ile, ilgili donanım tespit edildiğinde uygulamak.
- Adresleri yapılandırılabilir yapmak veya bir organizasyon hesabına taşımak.

---

## 7. Kimlik, marka ve lisans

**Durum tespiti**
- `etc/os-release`: `ID=kayra` var; `ID_LIKE=void`, `VERSION_ID`, `BUILD_ID` yok. Bazı araçlar ve hata raporları dağıtımı tanıyamaz.
- `kayraos.org` / `docs.kayraos.org` adreslerinin gerçekten var olduğu doğrulanmalı.
- Nonfree depo paketleri ve Nerd Font gibi üçüncü taraf lisanslar için bildirim dosyası yok.
- Kök dizinde README yok.

**Çözüm önerileri:**
- `os-release`'i paket sürümünden otomatik üretmek.
- `THIRD_PARTY_LICENSES` dosyası eklemek.
- Kök README: kurulum, güncelleme, hata bildirme.

---

## 8. Güvenlik

**Durum tespiti**
- `50-kayra-storage.rules`: aktif yerel oturumdaki herkes şifresiz disk formatlayabiliyor; güvenlik tamamen helper'ın doğruluğuna bağlı.
- `kayra-package-services` her kullanıcı sisteminde `kayra-builder` hesabı ve xbps-src altyapısı kuruyor.
- Canlı ortamda `live.autologin` açık; canlı ISO için normal, ancak kurulu sisteme sızmadığı doğrulanmalı.

**Çözüm önerileri:**
- Formatlama için `subject.isInGroup("kayra-admin")` + `polkit.Result.AUTH_SELF`.
- Derleme altyapısını isteğe bağlı bir pakete almak.

---

## 9. Repo düzeni

**Durum tespiti**
- `.git` dizini ~121 MB; ikili dosyalar (tar, zip) git geçmişinde birikiyor.
- `legacy/` klasörü ve `.aider*` dosyaları çalışma dizininde duruyor (gitignore'da olsalar da).
- Sürüm etiketi (tag) ve CHANGELOG yok.

**Çözüm önerileri:**
- İkili dosyalar için Git LFS veya Release asset'leri.
- `legacy/` klasörünü kaldırmak.
- `CHANGELOG` ve semver ya da tarih tabanlı sürüm şeması.

---

## 10. Genel inceleme: dağıtım ihtiyacından bağımsız öneriler

1. **Kalite güvencesi:** 127 betik için otomatik test/lint yok. CI'da `shellcheck`; kritik kütüphaneler (`settings-conf.sh`, `i18n.sh`, `sv-lib.sh`) için `bats` testleri.
2. **`/usr/local` → `/usr`:** Paketlenen dağıtım dosyaları `/usr` altında olmalı (Madde 1'in ön şartı).
3. **Kullanıcı yapılandırma migrasyonu:** `skel` güncellemeleri mevcut kullanıcılara ulaşmıyor; sürüm numaralı migrasyon katmanı en kritik eksiklerden biri.
4. **Servis mimarisi:** 15 runit servisi ve socket/handler yapısı tekrar eden kod içeriyor; `sv-lib.sh` genişletilerek ortak servis iskeleti oluşturulmalı.
5. **Paket listesinin büyüklüğü:** `libreoffice-fonts`, `gutenprint`, `base-devel`, `python3-pipx`, iki ayrı polkit ajanı (`polkit-gnome` ve `lxqt-policykit`). "Temel" ve "ek" olarak ayırmak ISO boyutunu ve saldırı yüzeyini küçültür.
6. **Dokümantasyon:** Geliştirici kuralları yalnızca `.opencode/agents/*.md` içinde; insan katkıcılar için `CONTRIBUTING.md` ve mimari belgesi eklenmeli.
7. **Gözlemlenebilirlik:** Güncelleme sonrası sağlık kontrolü yok (servisler ayakta mı, sürümler uyumlu mu); bir `kayra-doctor` aracı faydalı olur.
8. **Çeviri:** `lang/` yapısı var; eksik anahtarları CI'da tespit eden bir kontrol eklenebilir.

---

## Önerilen uygulama sırası

1. CI düzeltmeleri (Madde 5) ve ilk açılış betiği hataları (Madde 4): hızlı ve dağıtımı doğrudan engelleyen sorunlar.
2. Geliştiriciye özel ayarların ayrıştırılması (Madde 6), polkit sıkılaştırması (Madde 8).
3. İmzalı xbps deposu ve `kayra-repo` paketi (Madde 1–2).
4. `kayra-base` / `kayra-desktop` paketleri, `/usr` taşıması, INSTALL betikleri, kullanıcı migrasyon katmanı (Madde 1, 10.2–10.3).
5. Kurulum yolunun netleştirilmesi (Madde 3), README/lisans/sürümleme (Madde 7, 9).
