# LifeOS Yankı

![Yankı konuşurken](docs/magaza/konusma.webp)

[English](#english) · Türkçe

LifeOS'un sesli yapay zekâ ajanı. Yalnız Linux'ta çalışır ve LifeOS Folio'dan bağımsızdır; Folio kuruluysa onun araçlarını MCP üzerinden kullanır.

- **Dil:** Türkçe ve İngilizce. Ekran ve konuşma bilgisayarın dilini izler; Ayarlar › Genel › Dil'den değiştirilir.
- **Ses:** Codex (ChatGPT aboneliği, WebRTC realtime) ana sestir. Codex yoksa Gemini Live devreye girer.
- **Ağır işler:** Claude Code (`claude -p`) yapar ve açık MCP sunucularının yalnız okuyan araçlarını kullanır.
- **Modeller:** Ayarlar › Modeller'den Codex'in modeli, düşünmesi ve sesi (liste Codex'ten gelir, ▶ ile dinlenir), Claude'un modeli ve eforu, Gemini'nin sesi seçilir.
- **Uyandırma:** "Merhaba Yankı", "Yankı açıl" ya da "Ajan açıl" denince açılır. Tanıma Vosk ile bu bilgisayarda yapılır; hiçbir ses dışarı gitmez. Odada duyulan sözler bir yere yazılmaz; yalnız Ayarlar › Ses › Duyulanları günlüğe yaz açıksa `vosk/duyulan.log` dosyasına yazılır.
- **MCP:** Yerleşik iki sunucu var: LifeOS Folio (`lifeos_folio --mcp --dis`) ve LifeOS Linux (`lifeos mcp sun`). Ayarlar › MCP sunucuları'ndan stdio ile konuşan herhangi bir sunucu eklenebilir.
- **Onay:** Okuyan araçlar hiç onay istemez. LifeOS'un okuyan komutları `lifeos_read` aracıyla, okuyan `*_exec` araçları da LifeOS'un kendi okuma listesiyle onaysız çalışır. Değişiklik yapan bir araç önce onay ister; "evet", "evet, gönder" demek yeter; "evet ama bekle" ya da başka bir işin adı onay sayılmaz. Onay, konuşma servisinin sizin sesinizden çıkardığı yazıdan okunur, modelin kendi sözünden değil. Ekranda, kürede ya da pencere yoksa masaüstü bildiriminde de seçilir. Aynı anda birden çok iş onay isterse sırayla sorulur; konuşma kapanınca bekleyen onaylar düşer. Ekran için verilen "evet" o konuşma boyunca geçerlidir. "Hep izin ver" denen araçlar bir daha sormaz (silme, SMS, arama, ileti, ekran, destek ve genel `lifeos` aracında sunulmaz); Ayarlar › MCP sunucuları'ndan geri alınır.
- **Açılış:** "Merhaba Yankı" denince Yankı küre olarak (ön tanımlı), penceresiz (tepsi, bildirim ve ses) ya da tam ekran açılır (Ayarlar › Ses › Açılış). Ayarlar tam ekran olmadan kendi penceresinde açılır (tepsi menüsü, menüdeki "Ayarlar" ya da `lifeos-yanki --ayarlar`). KDE Plasma'da küreyi her zaman üstte ve görev çubuğunun dışında KWin'e bir betikle tutturur.
- **Yalnız benim sesim:** Ayarlar › Ses › Sesimi tanıt ile dört kısa cümle okunur; sesin izi (192 sayı, ses kaydı değil) bu bilgisayarda kalır. Açıkken uyandırma sözü, konuşma ve sesli onay yalnız o sese cevap verir; başka bir sesin sözü yok sayılır. Tanıma bu bilgisayarda yapılır (3D-Speaker CAM++, sherpa-onnx; model bir kez indirilir ve SHA-256 ile denetlenir). Bir kilit değildir: bir kayıt ya da çok benzer bir ses geçebilir.
- **Tepsi:** Pencere kapanınca sistem tepsisinde durur. Simgeye tıklayınca açılır; menüsünden yüzen küre, "Merhaba Yankı" ile açma, ayarlar ve çıkış seçilir. Ayarlar › Masaüstü'nden kapatılabilir; oturum açılınca başlaması da oradan açılıp kapanır.
- **Sesle kapatma:** "Kapan", "görüşürüz", "teşekkürler" (İngilizcede "stop", "goodbye", "thanks") denince konuşma biter ve pencere de kapanır (Ayarlar › Ses › Sesle kapat).
- **Görünüm:** Tam ekranda sekiz seçenek var: *Yankı* (dalga, enerji küresi, ağ), *Ağ* (geodezik küre), *Dalga* (ışık halkası), *Küre* (dönen nokta küresi ve ışık şeritleri), *Reaktör* (iç içe dönen halkalar), *Hologram* (tel kafes dünya), *Aura* (birbirine karışan renk bulutları) ve *Kehribar* (radar). Hepsi sesin gerçek seviye geçmişiyle oynar. İlk üçünün arka planı bir GLSL shader'ıdır (`shaders/yanki_nebula.frag`); diğerlerinde ızgara, altıgenler ya da renk bulutları vardır. Üst çubuktaki *Görünüm* düğmesi sıradakine geçer; Ayarlar › Ses › Görünüm'den de seçilir. Küçültünce masaüstünde her zaman üstte duran, sürüklenebilen bir küre olur. Ses kapalıyken ya da sessizken figürler daha seyrek çizilir; masaüstü hareketleri kapatmışsa durur.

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
- **Voice:** Codex (your ChatGPT subscription, WebRTC realtime) is the main voice; without Codex, Gemini Live takes over.
- **Heavy work:** Claude Code (`claude -p`) does it, with only the read-only tools of the enabled MCP servers.
- **Models:** Settings › Models picks Codex's model, thinking and voice (listed by Codex itself, with ▶ to hear it), Claude's model and effort, and Gemini's voice.
- **Wake word:** say "Merhaba Yankı" or "Yankı açıl". It is recognised on this computer with Vosk; no audio leaves it. Words heard in the room are not written anywhere, unless Settings › Voice › Log what is heard is on (`vosk/duyulan.log`).
- **MCP:** two servers come built in: LifeOS Folio (`lifeos_folio --mcp --dis`) and LifeOS Linux (`lifeos mcp sun`). Any stdio MCP server can be added in Settings › MCP servers.
- **Approval:** reading tools never ask. LifeOS's reading commands run through its `lifeos_read` tool, and its reading `*_exec` tools under LifeOS's own reading list, without asking. A tool that changes something asks first; saying "yes" or "yes, send it" is enough; a condition or another act is not a yes. The yes is read from what the voice service heard you say, never from what the model says. It can also be chosen on the screen, on the orb, or in a desktop notification when no window is open. Several asks come one after another, and those still waiting are refused when the conversation ends. A yes to the screen lasts for that conversation. Tools you chose "Always allow" for stop asking (not offered for deleting, SMS, calls, messages, the screen, support or the general `lifeos` tool); take that back in Settings › MCP servers.
- **Opening:** "Merhaba Yankı" opens Yankı as the orb (the default), with no window (tray, notifications and voice) or full screen (Settings › Voice › Opening). Settings open in a window of their own, not full screen (the tray menu, the menu's "Settings" action, or `lifeos-yanki --ayarlar`). On KDE Plasma a KWin script keeps the orb above other windows and out of the task manager.
- **Only my voice:** Settings › Voice › Teach my voice has you read four short sentences; the voice print (192 numbers, not a recording) stays on this computer. When on, the wake word, the conversation and a spoken yes answer that voice only; another voice is ignored. Recognition runs on this computer (3D-Speaker CAM++ through sherpa-onnx; the model is downloaded once and checked by SHA-256). It is not a lock: a recording or a very similar voice can pass.
- **Tray:** when the window closes, Yankı stays in the system tray. Click the icon to open it; the menu has the floating orb, the wake word, settings and quit. Both the tray and starting at login can be turned off in Settings › Desktop.
- **Close by voice:** saying "stop", "goodbye" or "thanks" ends the conversation and closes the window too (Settings › Voice › Close by voice).
- **Looks:** eight full-screen looks: *Yankı* (wave, energy orb, network), *Network* (geodesic sphere), *Wave* (ring of light), *Sphere* (a turning sphere of points with ribbons of light), *Reactor* (rings turning inside rings), *Hologram* (a wire globe), *Aura* (colour clouds breathing into each other) and *Amber* (a radar). All of them move with the real level history of the voice. The first three stand on a GLSL shader background; the others on a grid, hexagons or colour clouds. The *Look* button in the top bar moves to the next one; Settings › Voice › Look picks one. Minimised, Yankı becomes an orb that floats above the desktop and can be dragged anywhere. While nothing is said, the figures are drawn less often; when the desktop turns animations off, they stand still.

Build with `flutter build linux --release`, install with `packaging/linux/kur.sh --kullanici` (or without the option for a system-wide install with sudo). Settings live in `~/.local/share/tr.com.lifeos.Yanki/`; the Gemini key is kept in the desktop keyring (`secret-tool`). License: GPL-3.0.
