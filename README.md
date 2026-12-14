# Kayra OS

Void Linux (glibc, x86_64) tabanlı, Sway + Waybar + Fuzzel masaüstü ve runit
init kullanan bir Linux dağıtımı.

## Depo yapısı

| Yol | İçerik |
|---|---|
| `kayra-os/rootfs/` | ISO'ya eklenen overlay (betikler, servisler, yapılandırma) |
| `kayra-os/packages.txt` | ISO paket listesi |
| `packaging/xbps/` | Kayra xbps-src şablonları (tema, font, artwork) |
| `utils/` | Geliştirici araçları (`kayra-deploy`, `kayra-xbps-build.sh`) |
| `docs/` | Mimari ve dağıtım analizi belgeleri |
| `.github/workflows/build-iso.yml` | void-mklive ile ISO derleme iş akışı |

## Geliştirme

Kullanıcı betikleri ve kütüphaneler `kayra-os/rootfs/usr/` altında
geliştirilir. Bir değişikliği çalışan sisteme almak için:

```sh
sudo utils/kayra-deploy scripts
```

Görev listesi ve `all` kapsamı `utils/kayra-deploy` başlığında yazılıdır.
Kod kuralları `.opencode/agents/kayra_dev.md` dosyasındadır.

Eski `/usr/local` düzeninden gelen bir geliştirme sisteminde geçiş için:

```sh
sudo utils/kayra-deploy all
```

`all` yeni `/usr` ağacını kurar ve ardından
`/usr/bin/kayra-migrate-usr-local` ile eski Kayra dosyalarını temizler.

## ISO derleme

ISO, GitHub Actions üzerinde `workflow_dispatch` ile derlenir ve artefakt
olarak yüklenir:

```text
.github/workflows/build-iso.yml
```

Yerel derleme talimatları için `packaging/xbps/README.md` ve iş akışındaki
adımlara bakın.

## Güncelleme

Kurulu sistemlerde Kayra dosyaları için henüz paket tabanlı bir güncelleme
yolu yoktur; dosyalar ISO'ya ham overlay olarak girer. İmzalı xbps deposuna
geçiş planı ve mevcut eksikler `docs/dagitim-analizi.md` dosyasında
listelenmiştir.

Güncelleme veya sorun giderme sonrası sistem durumunu kontrol etmek için:

```sh
kayra-doctor
```

## Hata bildirimi

https://github.com/alierkanimrek/Kayra/issues

## Lisans

Kayra OS kaynak kodu MIT lisansı ile dağıtılır (`LICENSE`). Üçüncü taraf
bileşenler ve nonfree depo paketleri için `THIRD_PARTY_LICENSES` dosyasına
bakın.
