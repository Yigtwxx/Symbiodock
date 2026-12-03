# Agents sekmesi: canlı adım, model ve efor çipleri, bağlam çerçevesi

Tarih: 2026-12-03. Sahibi canlı maketlerden (artifact, ikinci tur) "canlı adım"ı seçti ve
açık kalan beş noktada önerileri onayladı ("önerileri yap").

## 1. Amaç

Açık adada `Agents` sekmesi tek oturumla neredeyse boş duruyordu: siyah alan, ortada tek
satır. Sekme artık oturumun o anki adımını, hangi model ve eforla çalıştığını ve bağlamının
ne kadar dolduğunu gösterir. Hook, izin ya da yeni bağımlılık yok; yalnızca Claude Code'un
zaten yazdığı transcript okunur.

## 2. Görünüm

**Canlı adım.** Oturum satırının altında, metin sütunuyla hizalı tek satır:
türün renginde 16 pt'lik yuvarlatılmış kare içinde işaret, araç adı (renkli, kalın), yanında
ayrıntı (eş aralıklı yazı, tek satır, sonu kesilir).

| Tür | Araçlar | Ayrıntı | İşaret, renk |
|---|---|---|---|
| Düzenleme | `Edit`, `MultiEdit`, `Write`, `NotebookEdit` | dosya adı | ✎ turuncu |
| Komut | `Bash` | komutun ilk satırı | $ mavi |
| Okuma | `Read` | dosya adı | ◱ gri |
| Arama | `Grep`, `Glob` | desen | ⌕ pembe |
| Alt ajan | `Agent`, `Task` | açıklama | ✦ aracın pet rengi |
| Web | `WebFetch`, `WebSearch` | sunucu / sorgu | ◎ camgöbeği |
| Düşünme | tur başladı, henüz araç yok | — | … beyaz |
| Diğer | geri kalan (MCP dahil) | MCP'de aracın adı | • beyaz |

Mor kullanılmaz (compact rengi), amber kullanılmaz (dikkat rengi).

- Çalışırken: turun son araç çağrısı. Adım değişince eski satır söner, yenisi belirir
  (0,25 sn); istirahatte hiçbir şey hareket etmez.
- Boşta ya da bitmişken: son turun özeti, soluk: `Edited 3 files · ran 4 commands · 2m ago`.
  Turun başı okunan kuyrukta yoksa (görüntü okuyan turlar kuyruğu hızla doldurur) sayılar
  eksik olacağından yalnızca son adım: `Last: Read Shot.png · 2m ago`. Turda araç yoksa satır yok.
- Soru bekleyen satırda (soru zaten alt satırda) ve compact sırasında adım satırı yok.

**Model ve efor.** Tek oturumda başlığın sağ sütununda (sekmelerin karşısı, bugün `1 working`
yazan yer) iki küçük çip: `Opus 5.5` ve beş çubuklu efor göstergesi + `high`. Tek oturumda
`1 working` özeti çiplere yer bırakır; durum zaten satırda yazıyor.

**Bağlam çerçevesi.** Tek oturumda adanın serbest kenarı (çentikte: sol kenar, alt kenar,
sağ kenar; yanaşık adada ekrana değmeyen kenarlar) bir dolum çizgisi olur. 2 pt, soluk iz
üstünde aracın pet renklerinde geçiş; doluluk kadar, yolun bir ucundan (çentikte sol üstten)
başlar. Doluluk %80'i geçince geçişin ucu compact morunu alır. Sağ altta küçük etiket:
`Context 64% · 128k / 200k`. Compact eşiği işareti konmaz: gerçek eşik dosyalarda yok.
Oturum çalışırken dolu kısımdan adanın içine çok hafif bir ışık vurur, kapalı adanın
altındaki çalışma ışığı gibi nefes alarak ama daha sakin: 4,8 sn'de bir (gücü %80–100,
erimi ~12–16 pt). Renkleri çizginin renkleridir ve kaymaz, böylece mor uçta ışık da mordur.
İlk sürümde aracın aurora renkleri yatayda akıyordu: mor ucun üstünde turuncu yanıyordu ve
yan kenar bütün boyunca birden renk değiştirdiği için yanıp sönüyor gibiydi.
Canlı taslakta (şimdiki, eski akan renkler, çizgi boyunca gezen parlaklık) sahibi: "şu anki
kalsın". Kenarda ~%25, içeride söner; üst üste binen
genişleyen çizgilerle çizilir (blur yok), hareket Core Animation'da. Boşta, bitmişken ve
soru beklerken ışık yok, yalnızca çizgi (0,35 sn'de söner). Reduce Motion'da sabit.
Sahibi: "kenarlarındaki çerçeveden içeriye doğru çok hafif ışık vursun"; sonra "sabit
sürekli yanmasın. Adanın altında olan kuzey ışıkları gibi yapabilir miyiz".

**İki ve daha fazla oturum.** Başlıkta çip ve kenarda çerçeve yok. Her satır kendi model
çipini ve efor çubuklarını durum yazısının soluna, bağlamını da metin sütununun altında ince
bir çizgi olarak taşır. Adım satırı her satırda kalır.

## 3. Veri

Hepsi transcript'in son 256 KB'ından (`ClaudeTranscriptPromptReader.tailSize`), dosya
değişmedikçe yeniden okunmaz. Satırlar sondan başa yürünür, `isSidechain` olanlar atlanır.

- **Adım:** son gerçek kullanıcı mesajından sonraki son `tool_use`.
- **Tur özeti:** aynı aralıkta düzenlenen farklı dosyaların ve `Bash` çağrılarının sayısı;
  zamanı son asistan kaydının `timestamp`'i. Turun başı kuyrukta değilse sayılar gösterilmez,
  son adım gösterilir (2026-12-03 canlı denemede bu oturumun son 256 KB'ı dört PNG okumasıyla
  dolmuştu ve tur 1 komut sayılıyordu).
- **Model:** son asistan kaydının `message.model`'i (`<synthetic>` atlanır). Görünen ad
  kimlikten: `claude-opus-5-5` → `Opus 5.5`, `claude-3-5-haiku-20241022` → `Haiku 3.5`.
- **Efor:** son asistan kaydının `effort` alanı (`low`, `medium`, `high`, `xhigh`, `max`);
  tanınmayan değerde çip yok.
- **Bağlam:** son asistan kaydının `usage`'ı: `input_tokens + cache_read_input_tokens +
  cache_creation_input_tokens`.
- **Pencere:** dosyalarda yazmıyor (2026-12-03'te bakıldı: oturum dosyası, transcript,
  ayarlar). Kural: model kimliğinde `[1m]` ya da `-1m` varsa 1M; oturum bir kez 200k'yı
  geçtiyse o oturum için 1M; yoksa 200k. Uygulama oturumu ilk gördüğünde transcript'in
  tamamını bir kez 4 MB'lık parçalarla tarar (200k'yı geçen ilk yanıtta durur); böylece
  uygulama açılmadan önce 200k'yı geçip compact ile altına inen oturum da 1M sayılır
  (2026-12-03: bu oturum 363k görmüştü, compact sonrası `196k / 200k` gösteriliyordu). Bilinen yanılgı:
  1M pencereli oturum 200k'yı geçene kadar 200k'ya göre gösterilir.

Yalnızca Claude Code. Codex ve diğer araçlarda bu bilgiler yok; satırları bugünkü gibi kalır.

## 4. Mimari

- Çekirdek (`SymbiodockCore`, testli): `AgentInsight` (adım, tur özeti, model, efor, bağlam),
  `ClaudeTranscriptInsightReader` (kuyruktan okuma), `AgentLabels`'a tur özeti ve bağlam
  etiketleri. `AgentSession.insight` (isteğe bağlı).
- Uygulama: `ClaudeCodeProvider` okuyucuyu transcript damgasıyla önbellekli çağırır ve 1M
  hatırasını tutar. `AgentsContent` adım satırını ve çok oturumlu çipleri çizer;
  `ExpandedIsland` başlık çiplerini ve `ContextRim`'i (serbest kenar yolu
  `TrackGlowOutline.island`'dan) çizer.
- Log'a adım, komut, dosya adı ya da model yazılmaz.

## 5. Bilinen sınırlar

- Pencere kuralı yukarıdaki yanılgıyı taşır.
- Adım, tarama aralığıyla güncellenir: `Agents` sekmesi açıkken saniyede bir.
- Komut satırı ekranda görünür (terminalde de görünen şey); ekran paylaşımı için gizleme
  seçeneği yok.

## 6. Doğrulama (2026-12-03)

- Çekirdek: 939 test. Okuyucu bu oturumun gerçek transcript'inde: adım `Bash …`, `Opus 5.5`,
  `high`, `Context 32% · 325k / 1M` (200k'yı geçtiği için 1M), okuma 2,7 ms.
- Ekran dışı görüntüler: `expanded-agents-step.png` (çalışırken, %64), `-step-full.png`
  (%88, mor uç ve etiket), `-step-idle.png` (tur özeti), `expanded-agents.png` (çok oturum:
  satırda çipler ve bağlam çizgisi).
- Canlı (Debug, `top`): bu oturum taranırken uygulama %0–0,8.
- Canlı görünüm görülemedi (ekran görüntüsü pencereleri göstermiyor).

## 7. Elle kontrol listesi

1. Tek Claude Code oturumu çalışırken adayı aç: satırın altında o anki adım, değişince
   yumuşak geçiş.
2. Başlığın sağında `Opus …` ve efor çipi; `1 working` yazısı yok.
3. Adanın sol, alt ve sağ kenarında bağlam çizgisi, sağ altta `Context …` etiketi; değer
   terminaldeki bağlam göstergesiyle aynı mertebede.
4. Oturum bitince satır `Edited … · ran … · …` ya da `Last: …` olur.
5. İkinci bir oturum açınca çerçeve ve başlık çipleri kalkar; her satırda çipler ve ince
   bağlam çizgisi.
6. Soru bekleyen satırda adım satırı yok, soru görünüyor.
7. `/compact` sırasında adım satırı yok, mor compact göstergesi bozulmuyor.
8. Yanaşık adada (alt kenar, yan kenar) çerçeve ekrana değmeyen kenarlarda.
9. Alt ajan dalları olan oturumda dal çizgisi peti hâlâ tam altından yakalıyor.
