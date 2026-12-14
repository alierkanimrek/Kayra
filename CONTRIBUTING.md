# Katkı Rehberi

Kayra OS'e katkı için teşekkürler. Bu belge insan katkıcılar için kısa bir
başlangıçtır; ayrıntılı kod kuralları `.opencode/agents/kayra_dev.md`
dosyasındadır. Mimari için `docs/mimari.md`, dağıtım/güncelleme planı için
`docs/dagitim-analizi.md` dosyasına bakın.

## Bileşen türleri

Her dosyayı önce sınıflandırın:

- **Kullanıcı betiği:** Masaüstü oturumunda (Sway, Waybar, Fuzzel) çalışır,
  `/usr/bin/kayra-*` altında yaşar ve oturum açan kullanıcı olarak
  çalışır.
- **Servis betiği:** runit tarafından denetlenir, `/etc/sv/<servis>/` ve
  `/usr/libexec/<servis>/` altında yaşar, root olarak çalışır ve masaüstü
  oturumu yoktur.

Kurallar sınıfa göre değişir; iki türü aynı değişiklikte ele alıyorsanız her
bölümü ilgili dosyaya uygulayın.

## Geliştirme döngüsü

1. Kaynağı `kayra-os/rootfs/` altında düzenleyin.
2. Gerekli görevle canlı sisteme kopyalayın:

   ```sh
   sudo utils/kayra-deploy scripts
   sudo utils/kayra-deploy services
   ```

   Görev listesi ve `all` kapsamı `utils/kayra-deploy` başlığındadır.

3. Değişikliği test edin. Çalışan sisteme zarar vermeyin; yıkıcı testleri VM
   veya ISO üzerinde yapın.

## Kalite kontrolleri

Değişiklik göndermeden önce:

```sh
# Sözdizimi
find kayra-os/rootfs -type f -exec grep -lE '^#!.*(bash|/sh)' {} + |
  xargs -r -n1 bash -n

# ShellCheck (yeni hatalar eklemeyin)
shellcheck -S error <değişen dosyalar>

# Kütüphane testleri
bats tests

# Çeviri katalogları
utils/kayra-check-translations.sh

# Eski /usr/local yolları
utils/kayra-check-paths.sh

# conf_files politikası
utils/kayra-check-conf-files.sh
```

Büyük kaynak arşivleri Git LFS ile izlenir (`assets/` altındaki `.tar.*` ve
`.zip` dosyaları). Klonlamadan önce `git lfs install` çalıştırın; LFS
kullanmayan bir klonda bu dosyaları değiştirmeyin.

CI bu kontrolleri çalıştırır. ShellCheck şu an rapor amaçlıdır; mevcut
hatalar temizlendikçe bloklayıcı hale getirilecektir.

## Kod kuralları (özet)

- Bash kullanın; basit tasarım, anlaşılır algoritma ve az bağımlılık.
- `export LC_ALL=C.UTF-8`; yorumlar, değişken adları ve log mesajları İngilizce.
- Değişkenleri tırnaklayın, girdiyi doğrulayın, anlaşılır hatayla durun.
- `eval` yok; güvenilmeyen veriyi shell'e enterpole etmeyin.
- Metin işlemede `awk`/`sed`, JSON'da `jq` tercih edin.
- Yeni bağımlılıkları `kayra-os/packages.txt` dosyasına ekleyin ve betik
  başlığında belirtin.

Kullanıcı betikleri için:

- Kütüphaneleri `/usr/lib/kayra/` altından mutlak yolla source edin;
  kullanmadan önce başlığını okuyun.
- Log için `klog.sh`, bildirim için `notify.sh`, çeviri için `i18n.sh`
  kullanın. `notify-send`'i doğrudan çağırmayın.
- Sürekli döngüleri `single_instance` ile koruyun.
- Fuzzel menülerinde `--log-no-syslog` kullanın ve açmadan önce
  `pkill -x fuzzel` çalıştırın; genişlik/kapatma için `kayra-lib.sh`
  yardımcılarını kullanın.
- Kullanıcıya görünen metni sabitlemeyin; `lang/` dosyalarına anahtar ekleyin.

Servis betikleri için:

- Dosyaları `root:root` ve kullanıcı tarafından yazılamaz tutun.
- Yeni servislerde `run`/`handler` iskeletini `sv-lib.sh` üzerinden kurun
  (`sv_service_init`, `sv_service_job_socket`, `sv_handler_begin`, ...).
- `run`: `#!/bin/bash`, `exec 2>&1`, sabit `PATH`, kısıtlayıcı `umask` ve
  gerçek süreci `exec`.
- Log için `logger -t <etiket> -p user.<seviye>`; tek satır, ANSI yok.
- IPC, kilit ve NDJSON zarfı için `socat-link.sh` API'sini kullanın.
- PID dosyası veya bayat kilit kullanmayın; `flock` tek kilittir.
- Socket'leri `/tmp` altına koymayın.

## Veri dosyalarını senkron tutun

- ISO paket listesi: `kayra-os/packages.txt`.
- Yazılım yöneticisi koruma listesi:
  `kayra-os/rootfs/usr/share/kayra/data/protected-packages.txt`.
  Betiklerin kullandığı komutları sağlayan paketler burada yer alır.
- Çeviri anahtarları: `kayra-os/rootfs/usr/share/kayra/lang/*.sh`
  (anahtar adları tüm dillerde aynı olmalı).
- Servis etkinleştirme listesi: `etc/default/kayra.conf` içindeki
  `enabled_services`.

## Dokümantasyon

- Betik ve kütüphane başlıkları API'nin tek kaynağıdır; davranış değişince
  başlığı aynı değişiklikte güncelleyin.
- Sürüm `VERSION` dosyasındadır; release etiketleri `vX.Y.Z` biçimindedir ve
  `VERSION` ile eşleşmelidir. Değişiklikleri `CHANGELOG.md` dosyasına yazın.
- Mimari değişikliklerde `docs/mimari.md`, dağıtım/güncelleme kararlarında
  `docs/dagitim-analizi.md` güncellenmelidir.

## Sürüm ve yayın

- Sürüm numarası `VERSION` dosyasındadır; `CHANGELOG.md` "Keep a Changelog"
  biçimini kullanır.
- Yayın etiketi `vX.Y.Z` biçiminde olmalı ve `VERSION` ile birebir eşleşmelidir;
  CI bunu kontrol eder.
- Yayın akışı:

  ```sh
  # VERSION ve CHANGELOG.md güncellendikten sonra
  git tag -a "v$(cat VERSION)" -m "Kayra OS $(cat VERSION)"
  git push origin "v$(cat VERSION)"
  ```

  Tag push'u ISO derlemesini, SHA256 dosyasını ve detached GPG imzasını
  (`KAYRA_GPG_PRIVATE_KEY` / `KAYRA_GPG_PASSPHRASE` secret'ları) üretip GitHub
  Release'e yükler.

## Hata bildirimi

https://github.com/alierkanimrek/Kayra/issues
