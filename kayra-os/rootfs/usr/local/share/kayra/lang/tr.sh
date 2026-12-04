#!/bin/bash

# User menu labels (icons and commands are defined in user-menu.sh)
declare -A user_menu=(
  [ADD_TO_GROUP]="Gruba ekle"
  [REMOVE_FROM_GROUP]="Gruptan çıkar"
  [CHANGE_PASSWORD]="Şifreyi değiştir"
  [ENV_VARS]="Ortam Değişkenleri"
  [HOME_USAGE]="Ev Dizini Kullanımı"
)

# System menu labels (icons and commands are defined in system-menu.sh)
declare -A system_menu=(
  [APPEARANCE_THEME]="Görünüm ve Tema"
  [LANGUAGE]="Dil"
  [KEYBOARD]="Klavye"
  [TOUCH_MOUSE]="Dokunma ve Fare"
  [DISPLAY]="Ekran"
  [DATETIME]="Tarih ve Saat"
  [PRINTING]="Yazıcıları Yönet"
  [POWER_MODE]="Güç Modu"
  [DEVICES]="Aygıtlar"
  [LOCK_SUSPEND]="Kilit ve Askıya Alma"
  [SERVICES]="Servisler"
  [SETTINGS]="Ayarlar"
  [STARTUP]="Açılış Komutları"
  [UPDATES]="Güncellemeleri Kontrol Et"
  [KEYBINDINGS]="Klavye Kısayolları"
)

# Appearance menu labels (icons and commands are defined in appearance-settings.sh)
declare -A appearance_menu=(
  [FONT]="Yazı Tipi"
  [FONT_SIZE]="Yazı Tipi Büyüklüğü"
  [CHANGE_THEME]="Temayı değiştir"
  [WALLPAPER]="Duvar Kağıdı"
)

# Keyboard menu labels (icons and commands are defined in keyboard-menu.sh)
declare -A keyboard_menu=(
  [LAYOUT]="Klavye Düzeni"
  [REPEAT_DELAY]="Tuş Tekrar Gecikmesi"
  [REPEAT_RATE]="Tuş Tekrar Hızı"
  [XKB_OPTIONS]="XKB Seçenekleri"
  [NUMLOCK]="Açılışta NumLock"
  [APPLY_SYSTEM]="Düzeni Sisteme Uygula"
)

# Common XKB options shown in the keyboard menu
declare -A keyboard_xkb_options=(
  [caps:escape]="Caps Lock'u Escape yap"
  [caps:swapescape]="Escape ve Caps Lock yer değiştir"
  [ctrl:nocaps]="Caps Lock'u Ctrl yap"
  [ctrl:swapcaps]="Ctrl ve Caps Lock yer değiştir"
  [grp:alt_shift_toggle]="Alt+Shift ile düzen değiştir"
  [grp:win_space_toggle]="Super+Space ile düzen değiştir"
  [grp:ctrl_shift_toggle]="Ctrl+Shift ile düzen değiştir"
  [compose:ralt]="Sağ Alt'ı Compose yap"
  [compose:menu]="Menü tuşunu Compose yap"
  [lv3:ralt_switch]="Sağ Alt'ı AltGr yap"
  [terminate:ctrl_alt_bksp]="Ctrl+Alt+Backspace ile X'i sonlandır"
  [shift:both_capslock]="İki Shift tuşu Caps Lock'u değiştir"
)

declare -A i18n_HOME_USAGE=(
  [NOTIFY_TITLE]="Ev dizini boyutu"
  [NOTIFY_MSG]="{HOME} Dizini {USAGE} yer kaplıyor."
  [NOTIFY_BUTTON]="Baobab'ı Aç"
)

declare -A i18n_CHANGE_PASSWD=(
  [WINDOW_TITLE]="Şifre değiştir"
  [NOTIFY_TITLE]="Şifre değiştirme"
  [MSG_NOT_INSTALLED]="{BIN} kurulu değil (xbps-install -S {BIN})"
  [MSG_TERMINAL_FAILED]="Terminal açılamadı. Şifre değiştirme başlatılmadı."
  [MSG_CANCELLED]="İşlem iptal edildi"
  [MSG_SUCCESS]="Şifre başarıyla değiştirildi."
  [MSG_FAILED]="Şifre değiştirilemedi. Mevcut şifre hatalı olabilir veya yeni şifre reddedilmiş olabilir."
)

declare -A i18n_WIFI_MENU=(
  [NOTIFY_TITLE]="Wi-Fi"
  [NOTIFY_DEVICE_NOT_FOUND]="Wi-Fi aygıtı bulunamadı"
  [NOTIFY_NO_NETWORKS]="Yakında ağ bulunamadı"
  [NOTIFY_COMMAND_NOT_FOUND]="Gerekli komut bulunamadı: {COMMAND}"
  [PROMPT_SELECT]="Bir Wi-Fi ağı seç"
  [PROMPT_PASSWORD]="Şifre: {SSID}"
  [PROMPT_LABEL]="wifi> "
  [PROMPT_PASSWORD_LABEL]="şifre> "
  [MSG_DISCONNECTED]="{SSID} bağlantısı kesildi"
  [MSG_DISCONNECT_FAILED]="{SSID} bağlantısı kesilemedi"
  [MSG_CONNECTED]="{SSID} ağına bağlanıldı"
  [MSG_CONNECT_FAILED]="{SSID} ağına bağlanılamadı (şifre yanlış olabilir)"
  [MSG_HIDDEN]="<Gizli Ağ>"
)

declare -A i18n_GROUP_MANAGEMENT=(
  [TITLE]="Grup Yönetimi"
  [NO_GROUPS_AVAILABLE]="Eklenebilecek bir grup bulunamadı."
  [GROUP_ADDED]="{USER} kullanıcısı '{GROUP}' grubuna eklendi."
  [ADD_FAILED]="'{GROUP}' grubuna ekleme işlemi başarısız oldu."
  [NO_GROUPS_TO_REMOVE]="Çıkarılabilecek bir grup bulunamadı."
  [GROUP_REMOVED]="{USER} kullanıcısı '{GROUP}' grubundan çıkarıldı."
  [REMOVE_FAILED]="'{GROUP}' grubundan çıkarma işlemi başarısız oldu."
  [WHEEL_REMOVE_CONFIRM]="'wheel' grubu sudo/polkit erişimi verir. {USER} kullanıcısı '{GROUP}' grubundan çıkarılırsa bu erişim kalkar. Devam edilsin mi?"
  [ACTION_REMOVE]="Çıkar"
  [ACTION_CANCEL]="Vazgeç"
  [RELOGIN_REQUIRED]="Değişikliğin geçerli olması için oturumu kapatıp yeniden açın."
  [MSG_MANAGER_UNAVAILABLE]="Grup servisi çalışmıyor."
)

declare -A i18n_USER_MENU=(
  [NOTIFY_TITLE]="Kullanıcı Menüsü"
  [MSG_SCRIPT_MISSING]="Menü komutu bulunamadı: {SCRIPT}"
)

declare -A i18n_ENV_SETTINGS=(
  [NOTIFY_TITLE]="Ortam Değişkenleri"
  [MENU_PROMPT]="Ortam değişkenlerinde ara"
  [ACTION_ADD]="Değişken ekle..."
  [ACTION_EDIT]="Düzenle"
  [ACTION_DELETE]="Sil"
  [ACTION_BACK]="Geri"
  [ACTION_CANCEL]="Vazgeç"
  [ACTION_CONFIRM]="Devam et"
  [PROMPT_NAME]="Değişken adı> "
  [PROMPT_VALUE]="{NAME} için değer> "
  [MSG_INVALID_NAME]="Geçersiz değişken adı: {NAME}. Harf, rakam ve alt çizgi kullanın; ilk karakter rakam olmamalı."
  [MSG_RESERVED_NAME]="'{NAME}' oturum tarafından yönetiliyor ve burada değiştirilemez."
  [MSG_DUPLICATE]="'{NAME}' zaten tanımlı."
  [MSG_INVALID_VALUE]="Değer tek satır olmalı ve en fazla {LIMIT} karakter olmalı."
  [MSG_CONFIRM_PATH]="PATH değiştirilirse oturumdaki komutlar bozulabilir. Devam edilsin mi?"
  [MSG_SAVED]="'{NAME}' ortam değişkeni kaydedildi."
  [MSG_MANUAL_OVERRIDE]="Kayra bloğu dışındaki mevcut '{NAME}' tanımının üzerine yazılacak."
  [MSG_DELETED]="'{NAME}' ortam değişkeni silindi."
  [MSG_WRITE_FAILED]="Ortam değişkenleri kaydedilemedi."
  [MSG_RELOGIN_REQUIRED]="Değişikliğin tüm uygulamalarda geçerli olması için oturumu kapatıp yeniden açın."
)

declare -A i18n_CONNECTION_CHECK=(
  [TOOLTIP_NO_WIFI_NO_INTERNET]="Wi-Fi aygıtı bulunamadı\nİnternet bağlantısı durumu: {CONNECTIVITY}\nTıkla: Ağ Yöneticisini aç"
)

declare -A i18n_NET_MONITOR=(
  [USAGE_ERROR]="Kullanım: {SCRIPT} --ethernet <desen1,desen2,...> --other <desen1,desen2,...>"
  [UNKNOWN_PARAMETER]="Bilinmeyen parametre: {PARAM}"
  [LABEL_ETHERNET]="Ethernet:"
  [LABEL_OTHER]="Diğer:"
)

declare -A i18n_WIFI_MONITOR=(
  [DEVICE_DISCONNECTED]=$'Aygıt: {DEVICE}\nDurum: Bağlı değil'
  [DEVICE_CONNECTED]=$'Aygıt: {DEVICE}\nSSID: {SSID}\nIP: {IP}\nSinyal: {SIGNAL}'
)

declare -A i18n_AIRPLANE_MONITOR=(
  [ON]="Uçak modu: Açık"
  [OFF]="Uçak modu: Kapalı"
)

declare -A i18n_MEMORY_MONITOR=(
  [MEMORY_AVAILABLE]=$'Kullanılabilir bellek: {RATIO}%'
  [TOP_PROCESSES]="En çok bellek kullanan süreçler:"
  [NOTIFY_TITLE]="Bellek azalıyor"
  [NOTIFY_LOW_MEMORY]=$'Kullanılabilir bellek %{RATIO} değerine düştü.'
)

declare -A i18n_TEMP_MONITOR=(
  [TEMP_ALERT]=$'CPU sıcaklığı: {TEMP}°C'
  [WARNING]=$'Uyarı: CPU sıcaklığı {WARN_TEMP}°C üzerinde'
  [NOTIFY_TITLE]="CPU aşırı ısınıyor"
  [NOTIFY_CRITICAL]=$'CPU sıcaklığı {SECONDS} saniyedir {CRIT}°C üzerinde. Lütfen soğutma sistemini kontrol edin.'
)

declare -A i18n_CUPS_MONITOR=(
  [JOBS_HEADER]="Bekleyen yazdırma işleri:"
  [JOB_LINE]="  {JOB}  {OWNER}  {SIZE}"
  [PRINTERS_HEADER]="Yazıcılar:"
  [PRINTER_LINE]="  {PRINTER}: {STATE}"
  [STATE_IDLE]="boşta"
  [STATE_PRINTING]="yazdırıyor"
  [STATE_DISABLED]="devre dışı"
  [STATE_UNAVAILABLE]="erişilemez"
  [DEFAULT_PRINTER]="Varsayılan yazıcı: {PRINTER}"
  [DEFAULT_NONE]="Varsayılan yazıcı yok"
  [NOTIFY_TITLE]="Yazdırma işi hatası"
  [NOTIFY_ERROR]="{PRINTER} yazıcısındaki {JOB} işi durdu: {STATE}"
)

declare -A i18n_CUPS_MENU=(
  [MENU_PROMPT]="Yazdırma kuyruğu"
  [CANCEL_TITLE]="Yazdırma işini iptal et"
  [CANCEL_CONFIRM]="{PRINTER} yazıcısındaki {JOB} işi iptal edilsin mi?"
  [CANCEL_YES]="İptal et"
  [CANCEL_NO]="Vazgeç"
  [CANCEL_FAIL_TITLE]="İptal başarısız"
  [CANCEL_FAIL]="{PRINTER} yazıcısındaki {JOB} işi iptal edilemedi."
)

declare -A i18n_APPEARANCE_MENU=(
  [MSG_NO_ITEMS]="Öğe bulunamadı"
  [NOTIFY_TITLE]="Görünüm Ayarları"
  [MSG_SCRIPT_MISSING]="Menü komutu bulunamadı: {SCRIPT}"
)

declare -A i18n_SETTINGS_MENU=(
  [MSG_NO_ITEMS]="Ayar bulunamadı"
  [LABEL_auto_theme]="Otomatik Tema Değişimi"
  [LABEL_auto_update]="Güncellemeleri Takip Et"
  [LABEL_auto_download]="Güncellemeleri Arka Planda İndir"
  [LABEL_plane_mode_icon]="Uçak Modu Simgesi"
  [LABEL_hide_setup_items]="İlk Kurulum Ayarlarını Gizle"
  [NOTIFY_TITLE]="Sistem Ayarları"
  [MSG_TOGGLED]="{LABEL}: {STATE}"
  [STATE_ON]="etkin"
  [STATE_OFF]="devre dışı"
  [ACTION_UNDO]="Geri al"
)

declare -A i18n_LOCK_SUSPEND=(
  [NOTIFY_TITLE]="Kilit ve Askıya Alma"
  [ITEM_LOCK]="Kilit süresi: {VALUE}"
  [ITEM_DISPLAY]="Ekranı kapat: {VALUE}"
  [ITEM_SUSPEND_BATTERY]="Pilde askıya al: {VALUE}"
  [ITEM_SUSPEND_AC]="AC'de askıya al: {VALUE}"
  [ITEM_BATTERY_LOW]="Düşük pil uyarısı: {VALUE}"
  [ITEM_BATTERY_CRITICAL]="Kritik pil askıya alma: {VALUE}"
  [ITEM_STATUS]="Otomatik askıya alma: {STATE}"
  [ITEM_RESET_USER]="Kullanıcı varsayılanlarına dön"
  [ITEM_RESET_SYSTEM]="Sistem varsayılanlarına dön"
  [NAME_LOCK]="Kilit süresi"
  [NAME_DISPLAY]="Ekranı kapat"
  [VALUE_NEVER]="Asla"
  [VALUE_MINUTES]="{MINUTES} dk"
  [VALUE_PERCENT]="%{PERCENT}"
  [STATE_ACTIVE]="etkin"
  [STATE_DEFERRED]="ertelendi"
  [STATE_DISABLED]="kapalı"
  [STATE_FAILED]="başarısız"
  [STATE_UNKNOWN]="bilinmiyor"
  [REASON_NONE]="yok"
  [REASON_PACKAGE]="paket işlemi"
  [REASON_CRITICAL]="kritik pil"
  [REASON_IDLE]="boşta kalma"
  [REASON_SUSPEND]="askıya alma isteği"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_SYSTEM_SAVED]="Sistem askıya alma politikası güncellendi"
  [MSG_INVALID_ORDER]="Kilit süresi ekran kapatma süresinden büyük olamaz"
  [MSG_INVALID_CRITICAL]="Kritik pil, düşük pil uyarısından düşük olmalıdır"
  [MSG_NOT_ADMIN]="Bu ayar sistem yöneticisi tarafından yönetiliyor"
  [MSG_SERVICE_DOWN]="Güç servisi çalışmıyor"
  [MSG_FAILED]="Ayar kaydedilemedi"
  [MSG_NO_SETTINGS]="Kullanıcı ayar dosyası bulunamadı"
  [MSG_RESET_USER]="Kullanıcı kilit ve ekran ayarları geri yüklendi"
  [MSG_RESET_SYSTEM]="Sistem askıya alma ve pil ayarları geri yüklendi"
  [MSG_STATUS_DETAIL]=$'Otomatik askıya alma: {STATE}\nEşik: {THRESHOLD}\nNeden: {REASON}'
  [PROMPT_LOCK]="Kilit süresi"
  [PROMPT_DISPLAY]="Ekranı kapat"
  [PROMPT_SUSPEND_BATTERY]="Pilde askıya al"
  [PROMPT_SUSPEND_AC]="AC'de askıya al"
  [PROMPT_BATTERY_LOW]="Düşük pil uyarısı"
  [PROMPT_BATTERY_CRITICAL]="Kritik pil askıya alma"
  [PROMPT_STATUS]="Otomatik askıya alma durumu"
  [MSG_SWAYIDLE_MISSING]="swayidle kurulu değil"
  [NOTIFY_LOW_BATTERY]="Pil düşük: %{PERCENT}"
  [NOTIFY_CRITICAL_BATTERY]="Pil çok düşük: %{PERCENT}"
)

declare -A i18n_SYSTEM_MENU=(
  [NOTIFY_TITLE]="Sistem Menüsü"
  [MSG_NO_ITEMS]="Öğe bulunamadı"
)

declare -A i18n_DATETIME_SETTINGS=(
  [NOTIFY_TITLE]="Tarih ve Saat"
  [MSG_NO_ZONES]="Saat dilimi bulunamadı"
  [MSG_NO_ITEMS]="Öğe bulunamadı"
  [MSG_SERVICE_UNAVAILABLE]="Zaman servisi çalışmıyor"
  [MSG_TIMEZONE_FAILED]="Saat dilimi {ZONE} olarak ayarlanamadı"
  [MSG_TIMEZONE_CHANGED]="Saat dilimi {ZONE} olarak ayarlandı"
  [MSG_TIMEZONE_PARTIAL]="Saat dilimi {ZONE} olarak ayarlandı, ancak /etc/rc.conf içindeki TIMEZONE ayarı kaldırılamadı."
  [MSG_RC_CONF_OVERRIDE]="/etc/rc.conf içinde hâlâ TIMEZONE ayarı var; açılışta seçimi geçersiz kılar."
  [MSG_NTP_ENABLED]="Otomatik saat (NTP) etkinleştirildi"
  [MSG_NTP_DISABLED]="Otomatik saat (NTP) devre dışı bırakıldı"
  [MSG_NTP_FAILED]="NTP ayarı değiştirilemedi"
  [MSG_CHRONY_MISSING]="chronyc kurulu değil; NTP durumu okunamıyor"
  [MSG_NTP_UNAVAILABLE]="NTP durumu okunamıyor"
  [MSG_STATUS]="Geçerli saat: {TIME}  |  {ZONE}  |  NTP: {NTP}"
  [LABEL_TIMEZONE]="Saat dilimi: {ZONE}"
  [LABEL_NTP]="Otomatik saat (NTP): {STATE}"
  [LABEL_NTP_DETAILS]="NTP ayrıntıları"
  [STATE_ON_SYNCED]="açık, eşitlendi"
  [STATE_ON_NOT_SYNCED]="açık, eşitlenmedi"
  [STATE_ON_UNAVAILABLE]="açık, durum okunamıyor"
  [STATE_OFF]="kapalı"
  [ZONE_UNKNOWN]="bilinmiyor"
  [PROMPT_TIMEZONE]="Saat dilimi: "
  [MSG_NTP_DETAILS]=$'Başvuru: {REFERENCE}\nKatman: {STRATUM}\nSistem farkı: {OFFSET} s\nÇevrimiçi kaynak: {SOURCES}\nArtık saniye durumu: {LEAP}'
)

declare -A i18n_DISPLAY_SETTINGS=(
  [NOTIFY_TITLE]="Ekran Ayarları"
  [MSG_MISSING_CMD]="Gerekli komut bulunamadı: {CMD}"
  [MSG_NO_SWAY]="Ekran bilgisi okunamadı."
  [MSG_NO_OUTPUTS]="Ekran çıkışı bulunamadı."
  [MSG_OUTPUT_INFO]="{MODE} @{REFRESH}Hz  x{SCALE}"
  [PROMPT_OUTPUT]="Ekran seçin"
  [PROMPT_ACTION]="İşlem seçin"
  [RESOLUTION]="Çözünürlük"
  [SCALE]="Ölçek"
  [ENABLE]="Etkinleştir"
  [DISABLE]="Devre dışı bırak"
  [STATE_DISABLED]="(devre dışı)"
  [MSG_APPLIED]="Ekran güncellendi ve kaydedildi: {NAME}"
  [MSG_SAVE_FAILED]="Ekran güncellendi ancak kaydedilemedi: {NAME}"
  [MSG_FAILED]="Ekran güncellenemedi: {NAME}"
)

declare -A i18n_SHOW_DEVICES=(
  [PROMPT_DEVICE]="Aygıt: "
  [MSG_NO_DEVICES]="Aygıt bulunamadı"
  [MSG_NO_DATA]="Aygıt verisi bulunamadı"
)

declare -A i18n_SHOW_DEVICE_MODS=(
  [MSG_MESG]="Modüller"
  [PROMPT_MODULE]="Modül: "
  [MSG_NO_MODULES]="Bu aygıt için modül bulunamadı"
  [MSG_NO_DATA]="Aygıt verisi bulunamadı"
  [MSG_DEVICE_NOT_FOUND]="Aygıt bulunamadı: "
  [MSG_BAD_DEVICE]="Bilinmeyen aygıt: "
  [MSG_ALREADY_IN_USE]="{MODULE} modülü zaten kullanımda."
  [ITEM_NVIDIA_DETECT]="Uygun NVIDIA sürücüsünü algıla"
  [MSG_USAGE]="Kullanım: show-device-mods.sh <aygıt>"
)

declare -A i18n_SHOW_SERVICES=(
  [NOTIFY_TITLE]="Servisler"
  [MSG_MESG]="Servisler"
  [PROMPT_SERVICE]="Servis: "
  [MSG_NO_SERVICES]="Servis bulunamadı"
  [LABEL_DISABLED]="devre dışı"
  [LABEL_FAILED]="başarısız"
  [LABEL_BOOT_OFF]="açılışta başlamaz"
  [MSG_MANAGER_UNAVAILABLE]="Servis yöneticisi çalışmıyor"
)

declare -A i18n_TOGGLE_SERVICE=(
  [NOTIFY_TITLE]="Servisler"
  [MSG_STARTED]="{SERVICE} servisi başlatıldı"
  [MSG_STOPPED]="{SERVICE} servisi durduruldu; açılışta yine başlar"
  [MSG_STOPPED_MANUAL]="{SERVICE} servisi durduruldu; açılışta başlamaz"
  [MSG_RESTARTED]="{SERVICE} servisi yeniden başlatıldı"
  [MSG_ENABLED]="{SERVICE} servisi etkinleştirildi ve başlatıldı"
  [MSG_DISABLED]="{SERVICE} servisi devre dışı bırakıldı"
  [MSG_BOOT_OFF]="{SERVICE} servisi açılışta başlamayacak"
  [MSG_BOOT_ON]="{SERVICE} servisi açılışta başlayacak"
  [MSG_ONCE]="{SERVICE} servisi bir kez çalıştırıldı"
  [MSG_PROTECTED]="{SERVICE} servisi durdurulamaz"
  [MSG_FAILED]="{SERVICE} servisi değiştirilemedi"
  [MSG_NOT_FOUND]="Servis bulunamadı: {SERVICE}"
  [MSG_MANAGER_UNAVAILABLE]="Servis yöneticisi çalışmıyor"
  [MSG_USAGE]="Kullanım: toggle-service.sh <servis-adı>"
  [MSG_DETAIL_TITLE]="Servis {SERVICE}"
  [MSG_NO_TERMINAL]="Terminal penceresi açılamadı"
  [ACTION_START]="Şimdi başlat"
  [ACTION_STOP]="Şimdi durdur"
  [ACTION_RESTART]="Yeniden başlat"
  [ACTION_ENABLE]="Etkinleştir ve başlat"
  [ACTION_DISABLE]="Servisi devre dışı bırak"
  [ACTION_BOOT_OFF]="Açılışta başlatmayı kapat"
  [ACTION_BOOT_ON]="Açılışta başlatmayı aç"
  [ACTION_DETAIL]="Ayrıntılar"
  [ACTION_ONCE]="Bir kez çalıştır"
  [ACTION_SHOW_LOGS]="Log kayıtlarını göster"
  [ACTION_CLOSE]="Kapat"
  [LABEL_STATE]="Durum"
  [LABEL_PID]="PID"
  [LABEL_BOOT]="Açılışta"
  [LABEL_CHECK]="Kontrol"
  [LABEL_PROTECTED]="korumalı"
  [STATE_RUNNING]="çalışıyor"
  [STATE_DOWN]="durdu"
  [STATE_DISABLED]="devre dışı"
  [STATE_FAILED]="başarısız"
  [STATE_UNKNOWN]="bilinmiyor"
  [BOOT_AUTO]="başlar"
  [BOOT_MANUAL]="başlamaz"
  [CHECK_OK]="hazır"
  [CHECK_FAILED]="hazır değil"
  [CHECK_UNDEFINED]="tanımlı değil"
)

declare -A i18n_SHOW_SERVICE_LOGS=(
  [LABEL_SERVICE]="Servis"
  [MSG_FOLLOWING]="Son 20 log kaydı gösteriliyor ve yeni kayıtlar izleniyor. Kapatmak için Ctrl+C."
  [MSG_LOG_UNAVAILABLE]="Log servisi çalışmıyor"
  [MSG_NOT_FOUND]="Servis bulunamadı"
  [MSG_INVALID_SERVICE]="Geçersiz servis adı"
  [MSG_USAGE]="Kullanım: kayra-show-service-logs.sh <servis-adı>"
)

declare -A i18n_FONT_SETTINGS=(
  [NOTIFY_TITLE]="Yazı Tipi Ayarları"
  [MSG_FONT_CHANGED]="Yazı tipi {FONT} olarak değiştirildi"
  [MSG_FONT_FAILED]="Yazı tipi {FONT} olarak değiştirilemedi"
  [MSG_NO_SETTINGS]="Ayar dosyası bulunamadı."
  [MSG_NO_FONTS]="Eş aralıklı yazı tipi bulunamadı."
  [PROMPT_SELECT]="Yazı tipi seç: "
  [PROMPT_FONT_SIZE]="Yazı tipi boyutu seç: "
  [MSG_SIZE_CHANGED]="Yazı tipi boyutu {SIZE} px olarak değiştirildi"
  [MSG_SIZE_FAILED]="Yazı tipi boyutu {SIZE} px olarak değiştirilemedi"
)

declare -A i18n_SET_LANGUAGE=(
  [NOTIFY_TITLE]="Dil"
  [MSG_CHANGED]="{LANG} olarak değiştirildi. Tüm uygulamalara uygulanması için oturumu kapatıp yeniden açın."
  [MSG_FAILED]="Dil değiştirilemedi: {LANG}"
  [MSG_PREPARING]="{LANG} için dil verisi hazırlanıyor..."
  [MSG_NO_LOCALE_DATA]="Arayüz dili {LANG} olarak ayarlandı, ancak {LOCALE} sistem yerel verisi üretilmemiş. Bir yönetici üretebilir; biçimlendirme ve bazı uygulamalar sistem dilinde kalır. Değişikliğin uygulanması için oturumu kapatıp yeniden açın."
  [MSG_NO_UI_DATA]="Kayra arayüzü için {LANG} çevirisi yok. İngilizce arayüz kullanılıyor; sistem yereli {LOCALE} olarak ayarlandı. Değişikliğin uygulanması için oturumu kapatıp yeniden açın."
  [MSG_NO_UI_AND_LOCALE]="Kayra arayüzü için {LANG} çevirisi yok; İngilizce kullanılıyor. Ayrıca {LOCALE} sistem yerel verisi üretilmemiş; bir yönetici üretebilir. Değişikliğin uygulanması için oturumu kapatıp yeniden açın."
)

declare -A i18n_LANGUAGE_SETTINGS=(
  [MSG_NO_LANGUAGES]="Dil veri dosyası bulunamadı."
  [NOTIFY_TITLE]="Dil"
  [MSG_FAILED]="Dil değiştirilemedi: {LANG}"
  [MSG_SYSTEM_DATA_MISSING]="sistem verisi üretilmemiş"
  [ADD_LANGUAGE]="Dil Ekle..."
  [SYSTEM_ONLY]="Kayra çevirisi yok"
  [MSG_ADD_UNAVAILABLE]="Dil ekleme yardımcısı bulunamadı."
)

declare -A i18n_LANGUAGE_ADD=(
  [NOTIFY_TITLE]="Dil Ekle"
  [PROMPT_SEARCH]="Ara: "
  [MSG_NO_LOCALES]="Eklenecek yeni UTF-8 yereli bulunamadı."
  [MSG_MISSING_TRANSLATION]="{CODE} için Kayra arayüz çevirisi yok. İngilizce arayüz kullanılacak. {LOCALE} dil menüsüne eklensin mi?"
  [BUTTON_ADD]="Ekle"
  [BUTTON_CANCEL]="Vazgeç"
  [MSG_ADDED]="{LOCALE} dil menüsüne eklendi."
  [MSG_FAILED]="{LOCALE} eklenemedi."
  [MSG_SERVICE_UNAVAILABLE]="Dil servisi kullanılamıyor."
  [MSG_INVALID_LOCALE]="Geçersiz yerel: {LOCALE}"
  [MSG_REGISTRY_MISSING]="Dil kayıt defteri bulunamadı."
  [MSG_LOCALE_DB_MISSING]="Yerel veritabanı bulunamadı."
)

declare -A i18n_KEYBOARD_SETTINGS=(
  [PROMPT_SELECT]="Klavye düzeni seç: "
  [NOTIFY_TITLE]="Klavye Düzeni"
  [MSG_CHANGED]="Klavye düzeni değiştirildi: {LAYOUT}"
  [MSG_VARIANT]="Varyant: {VARIANT}"
  [MSG_FAILED]="Klavye düzeni değiştirilemedi"
  [ERROR_DATA_NOT_FOUND]="Klavye veri dosyaları bulunamadı. Lütfen kayra-generate-keyboard-data.sh betiğini çalıştırın"
  [ERROR_SELECTION_NOT_FOUND]="Seçim klavye veritabanında bulunamadı"
  [ERROR_CONFIG_NOT_FOUND]="Klavye yapılandırma dosyası bulunamadı"
  [ERROR_NO_SELECTION]="Klavye düzeni verilmedi"
)

declare -A i18n_INPUT_SETTINGS=(
  [NOTIFY_TITLE]="Dokunma ve Fare"
  [MSG_NO_ITEMS]="Öğe bulunamadı"
  [MSG_NO_DEVICES]="Dokunmatik yüzey, fare veya dokunmatik ekran bulunamadı"
  [MSG_NO_SWAY]="Sway kullanılamıyor"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_FAILED]="Ayar kaydedilemedi"
  [MSG_RELOAD_FAILED]="Ayar kaydedildi, ancak Sway yeniden yüklenemedi"
  [MSG_RESET_DONE]="Giriş ayarları sıfırlandı"
  [MSG_RESET_DEVICE_DONE]="{DEVICE} ayarları sıfırlandı"
  [MSG_NO_UNUSED]="Kullanılmayan cihaz ayarı bulunamadı"
  [MSG_CONFIRM_RESET]="Tüm giriş ayarları sıfırlansın mı?"
  [MSG_CONFIRM_RESET_DEVICE]="{DEVICE} ayarları sıfırlansın mı?"
  [MSG_CONFIRM_CLEAN]="Bağlı olmayan {COUNT} cihazın ayarları kaldırılsın mı?"
  [BUTTON_RESET]="Sıfırla"
  [BUTTON_CANCEL]="İptal"
  [BUTTON_CLEAN]="Kaldır"
  [PROMPT_DEVICE]="Cihaz seç: "
  [PROMPT_VALUE]="Değer seç: "
  [PROMPT_ACTION]="İşlem seç: "
  [ITEM_TOUCHPAD]="Dokunmatik Yüzey"
  [ITEM_MOUSE]="Fare"
  [ITEM_TOUCHSCREEN]="Dokunmatik Ekran"
  [ITEM_DEVICES]="Cihaz Bazlı Ayarlar"
  [ITEM_RESET]="Giriş Ayarlarını Sıfırla"
  [ITEM_EDIT]="Ayarları düzenle"
  [ITEM_RESET_DEVICE]="Bu cihazı sıfırla"
  [ITEM_CLEAN]="Kullanılmayan cihaz ayarlarını kaldır"
  [TITLE_TOUCHPAD]="Dokunmatik Yüzey Ayarları"
  [TITLE_MOUSE]="Fare Ayarları"
  [TITLE_TOUCHSCREEN]="Dokunmatik Ekran Ayarları"
  [TITLE_DEVICE]="Cihaz Ayarları"
  [TYPE_TOUCHPAD]="Dokunmatik Yüzey"
  [TYPE_POINTER]="Fare"
  [TYPE_TOUCH]="Dokunmatik Ekran"
  [LABEL_tap]="Dokunarak Tıklama"
  [LABEL_tap_button_map]="Dokunma Tuş Eşlemesi"
  [LABEL_natural_scroll]="Doğal Kaydırma"
  [LABEL_dwt]="Yazarken Devre Dışı Bırak"
  [LABEL_dwtp]="Trackpoint Kullanılırken Devre Dışı Bırak"
  [LABEL_middle_emulation]="Orta Tuş Taklidi"
  [LABEL_scroll_method]="Kaydırma Yöntemi"
  [LABEL_scroll_button]="Kaydırma Düğmesi"
  [LABEL_scroll_button_lock]="Kaydırma Düğmesi Kilidi"
  [LABEL_scroll_factor]="Kaydırma Hızı"
  [LABEL_pointer_accel]="İşaretçi Hızı"
  [LABEL_accel_profile]="İvme Profili"
  [LABEL_left_handed]="Sol El Modu"
  [LABEL_click_method]="Tıklama Yöntemi"
  [LABEL_clickfinger_button_map]="Clickfinger Tuş Eşlemesi"
  [LABEL_drag]="Dokun ve Sürükle"
  [LABEL_drag_lock]="Sürükleme Kilidi"
  [LABEL_events]="Cihaz Olayları"
  [LABEL_map_to_output]="Ekrana Eşle"
  [LABEL_map_to_region]="Bölgeye Eşle"
  [LABEL_map_from_region]="Bölgeyi Yok Say"
  [LABEL_calibration_matrix]="Kalibrasyon Matrisi"
  [LABEL_rotation_angle]="Döndürme Açısı"
  [VALUE_enabled]="Açık"
  [VALUE_disabled]="Kapalı"
  [VALUE_none]="Yok"
  [VALUE_two_finger]="İki parmak"
  [VALUE_edge]="Kenar"
  [VALUE_on_button_down]="Düğme"
  [VALUE_disabled_on_external_mouse]="Harici fare bağlıyken kapalı"
  [VALUE_adaptive]="Uyarlanabilir"
  [VALUE_flat]="Sabit"
  [VALUE_button_areas]="Düğme alanları"
  [VALUE_clickfinger]="Clickfinger"
  [VALUE_lrm]="Sol, sağ, orta"
  [VALUE_lmr]="Sol, orta, sağ"
  [VALUE_enabled_sticky]="Açık (yapışkan)"
  [VALUE_default]="Varsayılan"
  [VALUE_mixed]="Karışık"
)

declare -A i18n_KEYBOARD_MENU=(
  [NOTIFY_TITLE]="Klavye"
  [ITEM_FORMAT]="{LABEL}: {VALUE}"
  [VALUE_MS]="{VALUE} ms"
  [VALUE_PER_SECOND]="{VALUE}/sn"
  [VALUE_ON]="açık"
  [VALUE_OFF]="kapalı"
  [VALUE_NONE]="yok"
  [VALUE_CUSTOM]="özel"
  [PROMPT_REPEAT_DELAY]="Tuş tekrar gecikmesi"
  [PROMPT_REPEAT_RATE]="Tuş tekrar hızı"
  [PROMPT_NUMLOCK]="Açılışta NumLock"
  [PROMPT_XKB_OPTIONS]="XKB seçeneklerinde ara: "
  [ACTION_ADD_CUSTOM]="Özel seçenek ekle..."
  [PROMPT_CUSTOM_XKB]="Özel XKB seçeneği (virgülle ayrılmış): "
  [MSG_INVALID_XKB_OPTION]="Geçersiz XKB seçeneği: {VALUE}"
  [ACTION_APPLY]="Uygula"
  [ACTION_CLEAR]="Tüm seçenekleri temizle"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_FAILED]="Klavye ayarı kaydedilemedi"
  [MSG_CONFIG_NOT_FOUND]="Klavye yapılandırma dosyası bulunamadı"
  [MSG_RELOAD_FAILED]="Ayar kaydedildi, ancak Sway yeniden yüklenemedi"
  [MSG_SYSTEM_APPLIED]="Düzen sisteme uygulandı: {LAYOUT}"
  [MSG_SYSTEM_FAILED]="Düzen sisteme uygulanamadı"
  [MSG_NO_LAYOUT]="Yapılandırılmış klavye düzeni yok"
  [MSG_SERVICE_DOWN]="Klavye servisi çalışmıyor"
)

declare -A I18N_REMOVABLE_STORAGE_MONITOR=(
  [NEW_STORAGE]="Yeni depolama birimi"
  [ACTION_OPEN]="Aç"
  [ACTION_MOUNT]="Bağla"
  [TOOLTIP_EMPTY]="Çıkarılabilir depolama aygıtı yok"
  [TOOLTIP_PRESENT]="Çıkarılabilir depolama aygıtları"
  [TOOLTIP_RIGHT_CLICK_INFO]="Sağ tık: Aygıtı çıkar"
)

declare -A I18N_REMOVABLE_MENU=(
  [MENU_TITLE]="Depolama"
  [TITLE]="Çıkarılabilir Diskler"
  [NO_PARTITIONS]="Çıkarılabilir bölüm yok"
  [MOUNT_FAILED]="Bağlama başarısız"
  [MOUNT_FAILED_MSG]="{DEVICE}"
)

declare -A I18N_REMOVABLE_EJECT_MENU=(
  [NO_DEVICES]="Bağlı çıkarılabilir aygıt yok"
  [EJECT_TITLE]="Çıkar"
  [EJECT_SUCCESS]="{DEVICE} güvenle çıkarılabilir"
  [EJECT_PARTIAL]="{DEVICE} ayrıldı (power-off desteklenmiyor olabilir, çıkarmak güvenli)"
  [EJECT_FAILED]="Çıkarma başarısız"
  [EJECT_FAILED_MSG]="Ayrılamayan (meşgul olabilir): {DEVICES}"
)



declare -A i18n_WAYBAR_CONFIG=(
  [APP_MENU_TOOLTIP]="Uygulama Menüsü\nSağ tık: Yazılımları kur/kaldır"
  [APP_PINS_TOOLTIP]="Sabitlenen uygulamalar\nSol tık: Uygulama ekle\nSağ tık: Komut ekle"
  [CLIPBOARD_TOOLTIP]="Sol tık: Pano Geçmişi\nSağ tık: Geçmişi Temizle"
  [IDLE_INHIBITOR_TOOLTIP_ACTIVATED]="Sunum modu: açık\nSol tık: Otomatik kilide ve ekran uykusuna izin ver"
  [IDLE_INHIBITOR_TOOLTIP_DEACTIVATED]="Sunum modu: kapalı\nSol tık: Ekranı uyanık tut"
  [BATTERY_TOOLTIP]="Kapasite: {capacity}% ({time})"
  [BATTERY_TOOLTIP_CHARGING]="Şarj Oluyor: {capacity}% (Dolmaya kalan: {time})"
  [SYSTEM_MENU_TOOLTIP]="Sistem Menüsü"
  [USER_MENU_TOOLTIP]="Kullanıcı Menüsü"
  [POWER_MENU_TOOLTIP]="Güç Menüsü"
  [NOTIFICATION_TOOLTIP]="Bildirim Merkezi"
)

declare -A i18n_APP_LAUNCHER=(
  [NOTIFY_TITLE]="Uygulama Menüsü"
  [PROMPT_SEARCH]="Uygulama ara: "
)

declare -A i18n_CLIPBOARD_MENU=(
  [NOTIFY_TITLE]="Pano Menüsü"
  [PROMPT_SEARCH]="Panoda ara: "
)

declare -A i18n_XBPS_MANAGER=(
  [NO_DATA]="Yazılım verileri indirilmemiş"
  [PACKAGES_PROMPT]="Paketler"
  [CATALOG_PREPARING]="Paket listesi hazırlanıyor..."
  [CATALOG_FAILED]="Paket listesi hazırlanamadı"
  [REPO_DATA_MISSING]="Depo verisi yok; depolar denetleniyor..."
  [SOURCE_CATALOG_PREPARING]="Kaynak paket listesi hazırlanıyor..."
  [SOURCE_CATALOG_FAILED]="Kaynak paket listesi hazırlanamadı; yalnızca ikili paketler gösteriliyor"
  [ACTION_DOWNLOAD]="Verileri indir"
  [LOCK_MSG]="Devam eden yazılım işlemleri var, sonuçlanmasını bekleyin lütfen."
  [REMOVE_CONFIRM]="{PACKAGE} Yazılımını kaldırmak istiyor musunuz?"
  [ACTION_REMOVE]="Kaldır"
  [REMOVE_OK]="Paket başarıyla kaldırıldı"
  [REMOVE_FAIL]="Paket kaldırılırken hata oluştu"
  [INSTALL_CONFIRM]="{PACKAGE} Yazılımını kurmak istiyor musunuz?"
  [INSTALL_OK]="Paket başarıyla kuruldu"
  [INSTALL_FAIL]="Paket kurulurken hata oluştu"
  [ACTION_INSTALL]="Kur"
  [CD_ERR]="Yazılım deposu bulunamıyor."
  [APP_NAME]="Yazılım Deposu"
  [LOCK_DOWNLOAD]="Yazılım bilgileri indiriliyor."
  [LOCK_PREPARE]="Yazılım derleme ortamı hazırlanıyor."
  [LOCK_REMOVE]="Yazılım kaldırılıyor: {PACKAGE}"
  [LOCK_INSTALL]="Yazılım sisteme kuruluyor: {PACKAGE}"
  [LOCK_UPDATE]="Yazılım deposu güncelleniyor."
  [LOCK_UPDATE_INFO]="Yazılım deposu güncel paket bilgileri indiriliyor."
  [LOCK_BUILD]="Yazılım derleniyor: {PACKAGE}"
  [DOWNLOAD_OK]="Yazılım bilgileri indirildi, kurulum için hazır."
  [INSTALLED_CONFIRM]="{PACKAGE} kurulu ve bir güncelleme var. Ne yapmak istersiniz?"
  [ACTION_UPDATE]="Güncelle"
  [ACTION_SYS_UPDATE]="Sistemi güncelle"
  [ACTION_CANCEL]="İptal"
  [ACTION_CLEAN]="Temizle"
  [ACTION_DISK_USAGE]="Disk Kullanımını Göster"
  [ACTION_OK]="Tamam"
  [UPDATE_PKG_OK]="Paket başarıyla güncellendi"
  [UPDATE_PKG_FAIL]="Paket güncellenirken hata oluştu"
  [UPDATE_CONFIRM]="{COUNT} paket: indirme {DOWNLOAD}, kurulum {INSTALL}, boş {FREE}. Sistem güncellensin mi?"
  [UPDATE_CLEAN_CONFIRM]="Yeterli boş alan yok (gereken {INSTALL}, boş {FREE}). Paket önbelleği ve tüm indirme önbelleği temizlenip devam edilsin mi?"
  [UPDATE_DOWNLOAD]="Güncellemeler indiriliyor ve kuruluyor."
  [UPDATE_SOURCE]="Kaynak paketler derleniyor: {PACKAGES}"
  [UPDATE_OK]="Sistem güncellendi"
  [UPDATE_NONE]="Sistem güncel"
  [DISK_LOW]="Yeterli boş disk alanı yok."
  [CHECK_UPDATES]="Güncellemeleri Kontrol Et"
  [UPDATES_PROMPT]="Güncellemeler"
  [UPDATES_TITLE]="Kullanılabilir güncellemeler: {COUNT}"
  [UPDATES_SOURCE_TAG]="(kaynak)"
  [UPDATES_BREAKDOWN]="{UPDATES} güncelleme, {NEW} yeni bağımlılık, {SOURCE} kaynak yeniden derleme"
  [TAG_INSTALLED]="[kurulu]"
  [TAG_SOURCE]="[kaynak]"
  [SERVICE_DOWN]="Paket servisi çalışmıyor"
  [SERVICE_BUSY]="Başka bir paket işlemi sürüyor; bitmesini bekleyin"
  [PHASE_PLANNING]="Hazırlanıyor"
  [PHASE_SOURCE_DOWNLOAD]="Kaynak verisi indiriliyor"
  [PHASE_BOOTSTRAP]="Derleme ortamı hazırlanıyor"
  [PHASE_BOOTSTRAP_UPDATE]="Derleme ortamı güncelleniyor"
  [PHASE_SOURCE_REFRESH]="Kaynak verisi yenileniyor"
  [PHASE_BUILDING]="Kaynaktan derleniyor: {PACKAGE}"
  [PHASE_BUILDING_GENERIC]="Kaynaktan derleniyor"
  [PHASE_INSTALLING]="Kuruluyor: {PACKAGE}"
  [PHASE_INSTALLING_GENERIC]="Paketler kuruluyor"
  [PHASE_REMOVING]="Kaldırılıyor: {PACKAGE}"
  [PHASE_REMOVING_GENERIC]="Paketler kaldırılıyor"
  [PHASE_CONFIGURING]="Yapılandırılıyor: {PACKAGE}"
  [PHASE_CONFIGURING_GENERIC]="Paketler yapılandırılıyor"
  [PHASE_REFRESH]="Depo bilgileri yenileniyor"
  [PHASE_CATALOG]="Paket listesi hazırlanıyor"
  [PHASE_DOWNLOADING]="Paketler indiriliyor"
  [PHASE_CLEANING]="Paketler temizleniyor"
  [PHASE_CHECKING]="Paketler denetleniyor"
  [PHASE_READING]="Paket bilgileri okunuyor"
  [NO_UPDATE_DATA]="Henüz güncelleme verisi yok"
  [MSG_NOT_FOUND]="Paket bulunamadı: {PACKAGE}"
  [INFO_BINARY]="İkili paket · indirme {DOWNLOAD} · kurulum {INSTALL}"
  [INFO_SOURCE]="Kaynak paket · derleme süresi değişebilir"
  [REVDeps_CONFIRM]="{PACKAGE} şunlar tarafından gerekli: {PACKAGES}. Bağımlılıklarla birlikte kaldırılsın mı?"
  [ACTION_REMOVE_DEPS]="Bağımlılıklarla kaldır"
  [PLAN_CHANGED]="Paket planı değişti; güncellemeleri yeniden denetleyin"
  [UPDATE_HELD]="{COUNT} tutulan paket güncelleme dışında"
  [UPDATE_STALE]="Depo verisi eski; son bilinen durum gösteriliyor"
  [UPDATE_PARTIAL]="Sistem güncellendi ancak bazı kaynak paketler başarısız oldu"
  [UPDATE_FAIL]="Sistem güncellemesi başarısız oldu"
  [REBOOT_REQUIRED]="Güncellemeyi tamamlamak için yeniden başlatma gerekli"
  [ACTION_REBOOT_NOW]="Şimdi yeniden başlat"
  [ACTION_LATER]="Sonra"
  [DOWNLOAD_FAIL]="Paket kaynak verisi hazırlanamadı"
)

declare -A i18n_POWER_MENU=(
  [ITEM_SHUTDOWN]="Kapat"
  [ITEM_REBOOT]="Yeniden Başlat"
  [ITEM_SUSPEND]="Askıya Al"
  [ITEM_LOGOUT]="Oturumu Kapat"
  [ITEM_LOCK]="Kilitle"
  [NOTIFY_TITLE]="Güç Menüsü"
  [LOCK_MSG]="Yazılım değişikliklerinin tamamlanmasını bekleyin"
  [MSG_BLOCKED]="Bu işlem engellendi."
  [MSG_UNKNOWN_ACTION]="Bilinmeyen işlem seçildi."
)

declare -A i18n_BLUETOOTH_MONITOR=(
  [ADAPTER_OFF]="Bluetooth: Kapalı"
  [DISCONNECTED]=$'Bluetooth: Açık\nBağlı cihaz yok'
  [CONNECTED]=$'Bluetooth: Bağlı\n{DEVICES}'
)

declare -A i18n_BLUETOOTH_MENU=(
  [NOTIFY_TITLE]="Bluetooth"
  [NOTIFY_NO_DEVICE]="Bluetooth adaptörü bulunamadı"
  [NOTIFY_COMMAND_NOT_FOUND]="Gerekli komut bulunamadı: {COMMAND}"
  [PROMPT_SELECT]="Bir Bluetooth cihazı seç"
  [PROMPT_LABEL]="bt> "
  [ACTION_POWER_ON]="Bluetooth'u aç"
  [ACTION_POWER_OFF]="Bluetooth'u kapat"
  [ACTION_SCAN]="Cihazları tara"
  [MSG_POWER_ON]="Bluetooth açıldı"
  [MSG_POWER_OFF]="Bluetooth kapatıldı"
  [MSG_POWER_FAILED]="Bluetooth güç durumu değiştirilemedi"
  [MSG_CONNECTED]="{NAME} bağlandı"
  [MSG_DISCONNECTED]="{NAME} bağlantısı kesildi"
  [MSG_CONNECT_FAILED]="{NAME} cihazına bağlanılamadı"
  [MSG_DISCONNECT_FAILED]="{NAME} bağlantısı kesilemedi"
  [MSG_PAIRED]="{NAME} eşleştirildi ve bağlandı"
  [MSG_PAIR_FAILED]="{NAME} eşleştirilemedi"
  [MSG_SCAN_STARTED]="Cihazlar taranıyor..."
  [MSG_NO_DEVICES]="Cihaz bulunamadı"
)

# NVIDIA sürücü tespiti (nvidia-detect.sh)
declare -A i18n_NVIDIA_DETECT=(
  [APP_NAME]="NVIDIA Sürücü"
  [MISSING_CMD]="Gerekli komut bulunamadı: {COMMAND}"
  [NO_GPU]="Bu sistemde NVIDIA GPU bulunamadı."
  [REPO_EMPTY]="Depolarda NVIDIA sürücü paketi bulunamadı."
  [DOWNLOAD_FAIL]="NVIDIA'dan desteklenen GPU listesi indirilemedi. Ağ bağlantınızı kontrol edin."
  [UNSUPPORTED]="Depolardaki hiçbir sürücü paketi {GPU} kartını desteklemiyor. Açık kaynak nouveau sürücüsünü düşünün."
  [RECOMMEND]=$'Algılanan: {GPU}\nÖnerilen sürücü: {PACKAGE}'
  [INSTALL_CONFIRM]="{PACKAGE} sürücü paketi kurulsun mu?"
  [ACTION_INSTALL]="Kur"
  [ALREADY_OK]="Zaten kurulu ve güncel: {PACKAGE} ({VERSION})."
  [UPDATE_INFO]="Kurulu: {INSTALLED} - mevcut: {AVAILABLE}."
  [UPDATE_HINT]="Paket yöneticinizle güncelleyin."
  [CONFLICT]="Uyarı: başka bir NVIDIA sürücü dalı da kurulu: {PACKAGES}."
)

# Sabitlenen uygulama çubuğu (waybar-app-pins.sh, waybar-app-pins-slot.sh)
declare -A i18n_APP_PINS=(
  [NOTIFY_TITLE]="Uygulama Çubuğu"
  [MENU_PROMPT]="Uygulama ekle"
  [COMMAND_PROMPT]="Komut"
  [REMOVE_ACTION]="Kaldır"
  [MSG_ADDED]="{APP} çubuğa eklendi"
  [MSG_CMD_ADDED]="{CMD} komutu çubuğa eklendi"
  [MSG_REMOVED]="{APP} çubuktan kaldırıldı"
  [MSG_NO_APPS]="Uygulama bulunamadı"
  [MSG_FULL]="Tüm slotlar dolu. Slot eklemek için: waybar-app-pins-slot.sh add"
  [MSG_SLOT_COUNT]="Sabitlenen slotlar (kullanılan/toplam): {COUNT}"
  [MSG_SLOT_ADDED]="Slot {INDEX} eklendi"
  [MSG_SLOT_REMOVED]="Slot {INDEX} kaldırıldı"
  [MSG_SLOT_LAST_FULL]="{INDEX} numaralı slot kullanımda, kaldırılamaz"
  [MSG_NO_SLOTS]="Kaldırılacak slot yok"
  [MSG_FAILED]="İşlem başarısız"
)

declare -A i18n_POWER_MODE_MENU=(
  [PROFILE_PERFORMANCE]="Performans"
  [PROFILE_BALANCED]="Dengeli"
  [PROFILE_POWER_SAVER]="Güç Tasarrufu"
  [PROFILE_AUTO]="Otomatik"
  [NOTIFY_TITLE]="Güç Modu"
  [MSG_SET]="Güç modu {PROFILE} olarak ayarlandı"
  [MSG_AUTO_SET]="Otomatik güç profiline geçildi"
  [MSG_SET_FAILED]="Güç modu ayarlanamadı"
  [MSG_SERVICE_UNAVAILABLE]="Güç servisi çalışmıyor"
)

# Startup commands menu labels (icons and commands are defined in autostart.sh)
declare -A autostart_menu=(
  [ADD]="Açılış komutu ekle"
  [REMOVE]="Açılış komutunu kaldır"
  [TOGGLE]="Açılış komutunu aç/kapat"
  [EDIT]="Açılış listesini düzenle"
  [RUN]="Açılış komutlarını şimdi çalıştır"
)

declare -A i18n_AUTOSTART=(
  [NOTIFY_TITLE]="Açılış Komutları"
  [PROMPT_ADD]="Komut"
  [MSG_ADDED]="Açılış komutu eklendi: {CMD}"
  [MSG_INVALID]="Geçersiz komut. # veya off: ile başlamamalı"
  [MSG_REMOVED]="Açılış komutu kaldırıldı: {CMD}"
  [MSG_TOGGLED]="{CMD}: {STATE}"
  [STATE_ON]="etkin"
  [STATE_OFF]="devre dışı"
  [MSG_NO_COMMANDS]="Açılış komutu bulunamadı"
  [MSG_EDIT_FAILED]="Açılış listesi açılamadı"
  [MSG_RUNNING]="Açılış komutları başlatılıyor"
  [MSG_READ_FAILED]="Açılış listesi okunamadı"
)

# Flathub deposu kurulumu (kayra-flatpak-setup.sh)
declare -A i18n_FLATPAK_SETUP=(
  [APP_NAME]="Flathub"
  [NOTIFY_TITLE]="Flathub Deposu"
  [MSG_NO_NETWORK]="Flathub'a ulaşmak için internet bağlantısı gerekli"
  [SCOPE_SYSTEM]="Sistem (tüm kullanıcılar)"
  [SCOPE_USER]="Kullanıcı (yalnızca ben)"
  [MSG_SETUP_OK]="Flathub {SCOPE} için hazır ({COUNT} uygulama)"
  [MSG_SETUP_FAIL]="Flathub {SCOPE} için kurulamadı"
  [MSG_INSTALL_OK]="{APP} {SCOPE} için kuruldu"
  [MSG_INSTALL_FAIL]="{APP} {SCOPE} için kurulamadı"
  [MSG_INVALID_APP]="Geçersiz uygulama kimliği: {APP}"
  [MSG_PRIVILEGE_FAIL]="Yetkilendirme başarısız"
  [MSG_USAGE]="Kullanım: kayra-flatpak-setup.sh [--repair] [UYGULAMA_KİMLİĞİ]"
  [MSG_UI_CONFIRM]="GNOME Software, Flatpak için grafik arayüzdür. Kurulum ekranı açılsın mı?"
  [MSG_UI_ADMIN_ONLY]="GNOME Software (Flatpak arayüzü) yalnızca kayra-admin üyeleri tarafından kurulabilir. Kurmak için bir yöneticiden yardım isteyin."
  [MSG_UI_OPEN]="Flatpak uygulamalarına göz atmak için GNOME Software açılsın mı?"
  [ACTION_INSTALL_UI]="Kurulumu aç"
  [ACTION_CANCEL]="Şimdi değil"
  [ACTION_OPEN]="Aç"
  [ACTION_CLOSE]="Kapat"
)

# Klavye kısayolu yönetimi (kayra-keybinding-settings.sh)
declare -A i18n_KEYBINDINGS=(
  [NOTIFY_TITLE]="Klavye Kısayolları"
  [TITLE]="Klavye Kısayolları"
  [TOOLTIP_SHORTCUT]="Kısayol: {SHORTCUT}"
  [TOOLTIP_NONE]="Kısayol: atanmamış"
  [ACTION_APPLY]="Değişiklikleri Uygula"
  [ACTION_APPLY_COUNT]="Değişiklikleri Uygula ({COUNT})"
  [ACTION_DISCARD]="Değişiklikleri Sil"
  [ACTION_ADD_KEY]="Kısayol Ekle"
  [ACTION_EDIT_SHORTCUTS]="Kısayolları Düzenle"
  [ACTION_ADD_APP_SHORTCUT]="Uygulamaya Kısayol Ekle"
  [ACTION_ADD_COMMAND]="Komut yaz..."
  [ACTION_CHANGE_KEY]="Kısayolu Değiştir"
  [ACTION_REMOVE_KEY]="Kısayolu Sil"
  [ACTION_EDIT_NAME]="Adı Düzenle"
  [ACTION_EDIT_COMMAND]="Komutu Düzenle"
  [ACTION_DELETE]="Sil"
  [ACTION_BACK]="Geri"
  [PROMPT_KEY]="Tuş seç: "
  [PROMPT_SHORTCUT]="Kısayol (örn. Mod4+Shift+s): "
  [PROMPT_APPLICATION]="Uygulama veya araç seç: "
  [PROMPT_EDIT]="Kısayol seç: "
  [PROMPT_NAME]="Ad: "
  [PROMPT_COMMAND]="Komut: "
  [MSG_NO_FREE_KEYS]="Bu değiştirici için boş tuş kalmadı."
  [MSG_CONFLICT]="Bu kısayol zaten kullanımda."
  [MSG_INVALID]="Geçersiz kısayol."
  [MSG_READ_FAILED]="Kısayol verisi okunamadı."
  [MSG_WRITE_FAILED]="Kısayol verisi yazılamadı."
  [MSG_DRAFT_CORRUPT]="Bekleyen değişiklik dosyası geçersiz."
  [MSG_APPLY_FAILED]="Değişiklikler uygulanamadı."
  [MSG_APPLIED]="Klavye kısayolları uygulandı."
  [MSG_DISCARDED]="Bekleyen değişiklikler silindi."
  [MSG_ASSIGNED]="{NAME}: {SHORTCUT}"
  [MSG_REMOVED]="Kısayol kaldırıldı."
  [MSG_UPDATED]="Kayıt güncellendi."
  [MSG_DELETED]="Kayıt silindi."
  [MSG_NO_ASSIGNED]="Atanmış kısayol yok."
  [MSG_NO_CHANGES]="Uygulanacak değişiklik yok."
  [TERMINAL]="Terminal"
  [FILE_MANAGER]="Dosya Gezgini"
  [BROWSER]="Varsayılan Tarayıcı"
  [PRESENTATION_MODE]="Sunum Modu"
  [SCREENSHOT]="Ekran Görüntüsü"
  [CLIPBOARD_CLEAR]="Panoyu Temizle"
  [VOLUME_MUTE]="Sesi Sustur"
  [VOLUME_DOWN]="Ses Kıs"
  [VOLUME_UP]="Ses Aç"
  [MIC_MUTE]="Mikrofonu Sustur"
  [MEDIA_PLAY]="Oynat/Duraklat"
  [MEDIA_PREV]="Önceki Parça"
  [MEDIA_NEXT]="Sonraki Parça"
  [MEDIA_STOP]="Durdur"
  [BRIGHTNESS_DOWN]="Parlaklığı Azalt"
  [BRIGHTNESS_UP]="Parlaklığı Artır"
)
