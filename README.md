# LifeOS Yankı

![Yankı konuşurken](docs/magaza/konusma.webp)

[English](#english) · Türkçe

LifeOS'un sesli yapay zekâ ajanı. Yalnız Linux'ta çalışır ve LifeOS Folio'dan bağımsızdır; Folio kuruluysa onun araçlarını MCP üzerinden kullanır.

- **Dil:** Türkçe ve İngilizce. Ekran ve konuşma bilgisayarın dilini izler; Ayarlar › Genel › Dil'den değiştirilir.
- **Ses:** Codex (ChatGPT aboneliği, WebRTC realtime) ya da Gemini Live (kendi anahtarınızla). Ayarlar › Yapay zekâ'dan seçilir; *Otomatik*'te Codex'te oturum açıksa Codex, değilse Gemini konuşur.
- **Ad:** Ayarlar › Genel › Adı'ndan yardımcıya istediğiniz ad verilir; kendini o adla tanıtır ve o adla çağrılır. Ses tanımanın sözcük dağarcığında olmayan bir ad seçilirse Ayarlar bunu söyler: o adla seslenince açılmaz.
- **Ağır işler:** Claude Code (`claude -p`) yapar ve açık MCP sunucularının yalnız okuyan araçlarını kullanır. Ekran, site ve uygulama işleri Claude'a gitmez; konuşan yapay zekâ kendisi yapar.
- **Modeller:** Codex'in modeli, düşünmesi, *Hızlı yanıt* (öncelikli sıra; kota daha hızlı harcanır) ve sesi (ChatGPT hesabının sesi; ▶ ile dinlenir), Claude'un modeli ve eforu, Gemini'nin modeli (3.8 Live ya da Extended Thinking), düşünmesi, 30 sesinden biri ve mikrofon duyarlılığı seçilir. Gemini anahtarı kaydedilirken Google'a sorularak denenir.
- **Uyandırma:** "Yankı", "Merhaba Yankı", "Hey Yankı" ya da "Yankı açıl" denince açılır. Kendi verdiğiniz adla da çağrılır; ses tanımanın sözlüğünde olmayan bir ad benzer seslerle dinlenir, her zaman tutmayabilir. Tanıma Vosk ile bu bilgisayarda yapılır; hiçbir ses dışarı gitmez. Odada duyulan sözler bir yere yazılmaz; yalnız Ayarlar › Ses › Duyulanları günlüğe yaz açıksa `vosk/duyulan.log` dosyasına yazılır.
- **MCP:** Yerleşik iki sunucu var: LifeOS Folio (`lifeos_folio --mcp --dis`) ve LifeOS Linux (`lifeos mcp sun`). Ayarlar › MCP sunucuları'ndan stdio ile konuşan herhangi bir sunucu eklenebilir.
- **Onay:** Okuyan araçlar hiç onay istemez. Site, uygulama ve müzik açmak, ekranda çalışmak, ses, parlaklık ve ajandaya kayıt da istemez. Önce onay isteyenler: silme, kurma ve kaldırma, güncelleme, sistem, servis ve sunucu ayarı, destek, genel `lifeos` aracı, SMS, arama, ileti, dosya gönderme ve kapatma. Ayarlar › Bilgisayar › *Her değişiklikte sor* açılırsa bütün değişiklikler sorulur. "Evet", "evet, gönder" demek yeter; "evet ama bekle" ya da başka bir işin adı onay sayılmaz. Onay, konuşma servisinin sizin sesinizden çıkardığı yazıdan okunur, modelin kendi sözünden değil. Ekranda, kürede ya da masaüstü bildiriminde de seçilir. Birden çok iş onay isterse sırayla sorulur; konuşma kapanınca bekleyenler düşer. "Hep izin ver" denen araçlar bir daha sormaz (silme, SMS, arama, ileti, destek ve genel `lifeos` aracında sunulmaz); Ayarlar › MCP sunucuları'ndan geri alınır.
- **Açılış:** "Merhaba Yankı" denince Yankı küre olarak (ön tanımlı), penceresiz (tepsi, bildirim ve ses) ya da tam ekran açılır (Ayarlar › Görünüm › Seslenince). Ayarlar tam ekran olmadan kendi penceresinde açılır (tepsi menüsü, menüdeki "Ayarlar" ya da `lifeos-yanki --ayarlar`). KDE Plasma'da küreyi her zaman üstte ve görev çubuğunun dışında KWin'e bir betikle tutturur.
- **Küçük Yankı:** Küçültünce masaüstünde her zaman üstte duran cam bir küre olur. Tam ekrandayken bilgisayarı kullanacağı bir iş başlayınca (site ya da uygulama açma, ekranda çalışma) kendiliğinden küçülür ve klavyeyi alttaki pencereye bırakır (Ayarlar › Bilgisayar › *İşe başlayınca küçülsün*). Söylenenler ve onaylar yanında açılan şeritte görünür; söz bitince şerit kapanır, boş alanı tıklamaları alttaki pencereye geçirir. Dokununca konuşma açılıp kapanır; sürüklenerek taşınır ve yeri hatırlanır (`kure-yeri.json`).
- **Yalnız benim sesim:** Ayarlar › Ses › Sesimi tanıt ile yedi kısa cümle okunur ve sonunda denenir; sesin izi (her cümle için 192 sayı, ses kaydı değil) bu bilgisayarda kalır. Açıkken başka bir sesin sözüne cevap verilmez ve araç çalıştırılmaz. "Evet" gibi bir saniyeden kısa sözlerden ses kesin seçilemez: konuşma sizinse ve araya başka ses girmemişse sizin sayılır. *Ses denetimi* sıkı, dengeli ya da esnek seçilir. Tanıma bu bilgisayarda yapılır (3D-Speaker CAM++, sherpa-onnx; model bir kez indirilir ve SHA-256 ile denetlenir). Bir kilit değildir: bir kayıt ya da çok benzer bir ses geçebilir.
- **Tepsi:** Pencere kapanınca sistem tepsisinde durur. Simgeye tıklayınca açılır; menüsünden yüzen küre, "Merhaba Yankı" ile açma, ayarlar ve çıkış seçilir. Ayarlar › Görünüm'den kapatılabilir; oturum açılınca başlaması da oradan açılıp kapanır.
- **Sesle kapatma:** "Kapan", "görüşürüz", "teşekkürler" (İngilizcede "stop", "goodbye", "thanks") denince konuşma biter ve pencere de kapanır (Ayarlar › Ses › Sesle kapat).
- **Görünüm:** Tam ekranda sekiz seçenek var: *Yankı* (dalga, enerji küresi, ağ), *Ağ* (geodezik küre), *Dalga* (ışık halkası), *Küre* (dönen nokta küresi ve ışık şeritleri), *Reaktör* (iç içe dönen halkalar), *Hologram* (tel kafes dünya), *Aura* (birbirine karışan renk bulutları) ve *Kehribar* (radar). Hepsi sesin gerçek seviye geçmişiyle oynar. İlk üçünün arka planı bir GLSL shader'ıdır (`shaders/yanki_nebula.frag`); diğerlerinde ızgara, altıgenler ya da renk bulutları vardır. Üst çubuktaki *Görünüm* düğmesi sıradakine geçer; Ayarlar › Görünüm'den de seçilir. Ses kapalıyken ya da sessizken figürler daha seyrek çizilir; masaüstü hareketleri kapatmışsa durur.

## Derleme ve kurulum

```bash
flutter build linux --release
```

```bash
packaging/linux/kur.sh --kullanici
```

`--kullanici` ile `~/.local` altına kurulur. Sistem geneli için seçeneksiz çalıştırın: `/opt/lifeos-yanki` ve `/usr/bin/lifeos-yanki` olarak kurulur, sudo ister. Kaldırmak için `--kaldir` kullanın.

## Komutlar

| Komut | Ne yapar |
|---|---|
| `lifeos-yanki` | Tam ekranı açar (açıksa öne getirir) |
| `lifeos-yanki --arka` | Pencere açmadan uyandırma sözünü dinler |
| `lifeos-yanki --ayarlar` | Ayarları kendi penceresinde açar |
| `lifeos-yanki --kapan` | Açık olan Yankı'yı kapatır (açık değilse hiçbir şey yapmaz) |

## Veriler

`~/.local/share/tr.com.lifeos.Yanki/`

- `ses.json`: ses ayarları
- `mcp.json`: MCP sunucuları ve "hep izin ver" denen araçlar
- `ses-izi.json`: ses izi (yalnız sayılar, izinler 0600) ve `ses-izi/`: ses tanıma modeli
- `yanki/`: kilit dosyası

Gemini anahtarı dosyada değil, masaüstünün anahtarlığında (`secret-tool`) saklanır.

## Testler

```bash
flutter test
```

```bash
YANKI_MCP=1 flutter test test/mcp_probe_test.dart
```

```bash
YANKI_SHOTS=/tmp/yanki flutter test test/figures_render_test.dart
```

İkincisi bu bilgisayardaki gerçek MCP sunucularıyla konuşur. Üçüncüsü görünümleri PNG olarak çizer.

## Kaynak

Ses katmanı, LifeOS Folio'nun Folio Ajan'ından (`evrak convert/lib/services/voice`) ayrıldı. Folio'ya özel UYAP/UETS PIN köprüsü, dava oturumu ve Folio'nun iç yapay zekâ katmanı çıkarıldı; Folio'nun yerine geçen tek şey onun MCP sunucusudur.

## English

![Yankı speaking](docs/magaza/konusma-en.webp)

LifeOS's voice AI assistant, for Linux only. It stands on its own; when LifeOS Folio is installed, it uses Folio's tools over MCP.

- **Language:** Turkish and English. The screens and the conversation follow the computer's language; change it in Settings › General › Language.
- **Voice:** Codex (your ChatGPT subscription, WebRTC realtime) or Gemini Live (with your own key), chosen in Settings › AI; *Automatic* takes Codex when it is signed in, otherwise Gemini.
- **Name:** Settings › General › Name gives the assistant a name of your own; it goes by that name and is called by it. Settings says so when the speech recognition does not know the word, in which case calling it does not open Yankı.
- **Heavy work:** Claude Code (`claude -p`) does it, with only the read-only tools of the enabled MCP servers. Screen, site and app work never goes to Claude; the speaking AI does it itself.
- **Models:** Codex's model, thinking, *Fast answers* (the priority tier; it spends the quota faster) and voice (your ChatGPT account's; ▶ to hear it), Claude's model and effort, Gemini's model (3.8 Live or Extended Thinking), thinking, one of its 30 voices and microphone sensitivity. A Gemini key is tried with Google when it is saved.
- **Wake word:** say "Yankı", "Merhaba Yankı", "Hey Yankı" or "Yankı açıl". The name you gave works too; one that is not in the recogniser's dictionary is listened for by similar sounds and may be missed. It is recognised on this computer with Vosk; no audio leaves it. Words heard in the room are not written anywhere, unless Settings › Voice › Log what is heard is on (`vosk/duyulan.log`).
- **MCP:** two servers come built in: LifeOS Folio (`lifeos_folio --mcp --dis`) and LifeOS Linux (`lifeos mcp sun`). Any stdio MCP server can be added in Settings › MCP servers.
- **Approval:** reading tools never ask, nor do opening sites, apps and music, working on the screen, volume, brightness and agenda entries. These ask first: deleting, installing and removing, updates, system, service and server settings, support, the general `lifeos` tool, SMS, calls, messages, sending files and shutting down. Settings › Computer › *Ask before every change* makes every change ask. Saying "yes" or "yes, send it" is enough; a condition or another act is not a yes. The yes is read from what the voice service heard you say, never from what the model says. It can also be chosen on the screen, on the orb, or in a desktop notification. Several asks come one after another, and those still waiting are refused when the conversation ends. Tools you chose "Always allow" for stop asking (not offered for deleting, SMS, calls, messages, support or the general `lifeos` tool); take that back in Settings › MCP servers.
- **Opening:** "Merhaba Yankı" opens Yankı as the orb (the default), with no window (tray, notifications and voice) or full screen (Settings › Look › When called). Settings open in a window of their own, not full screen (the tray menu, the menu's "Settings" action, or `lifeos-yanki --ayarlar`). On KDE Plasma a KWin script keeps the orb above other windows and out of the task manager.
- **The small Yankı:** minimised, it is a glass orb that stays above the desktop. From full screen it shrinks by itself when it is about to use the computer (opening a site or an app, working on the screen) and hands the keyboard to the window beneath (Settings › Computer › *Shrink when it starts working*). What is said and what it asks show in a capsule that opens beside it and closes again; the empty room around it lets clicks through. Tap it to start or stop talking; drag it anywhere, and it remembers the place (`kure-yeri.json`).
- **Only my voice:** Settings › Voice › Teach my voice has you read seven short sentences and tries it at the end; the voice print (192 numbers a sentence, not a recording) stays on this computer. When on, another voice gets no answer and runs no tool. A word under a second, like "yes", cannot be told for certain: it counts as yours when the conversation is yours and no other voice has cut in. *Voice check* is strict, balanced or loose. Recognition runs on this computer (3D-Speaker CAM++ through sherpa-onnx; the model is downloaded once and checked by SHA-256). It is not a lock: a recording or a very similar voice can pass.
- **Tray:** when the window closes, Yankı stays in the system tray. Click the icon to open it; the menu has the floating orb, the wake word, settings and quit. Both the tray and starting at login can be turned off in Settings › Look.
- **Close by voice:** saying "stop", "goodbye" or "thanks" ends the conversation and closes the window too (Settings › Voice › Close by voice).
- **Looks:** eight full-screen looks: *Yankı* (wave, energy orb, network), *Network* (geodesic sphere), *Wave* (ring of light), *Sphere* (a turning sphere of points with ribbons of light), *Reactor* (rings turning inside rings), *Hologram* (a wire globe), *Aura* (colour clouds breathing into each other) and *Amber* (a radar). All of them move with the real level history of the voice. The first three stand on a GLSL shader background; the others on a grid, hexagons or colour clouds. The *Look* button in the top bar moves to the next one; Settings › Look picks one. While nothing is said, the figures are drawn less often; when the desktop turns animations off, they stand still.

Build with `flutter build linux --release`, install with `packaging/linux/kur.sh --kullanici` (or without the option for a system-wide install with sudo). Settings live in `~/.local/share/tr.com.lifeos.Yanki/`; the Gemini key is kept in the desktop keyring (`secret-tool`). License: GPL-3.0.
