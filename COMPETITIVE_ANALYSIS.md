# Rakip analizi ve bağımsız değerlendirme (2026-09-19)

İki ayrı Opus ajanının çıktısının özeti.
**Ajan A** `electric_sql_flutter_client`'tan yola çıkıp her dilden ~30 alternatifi taradı, en iyi 8'ini seçti.
**Ajan B**'ye yalnızca o 8 ismin adı + URL'si verildi (A'nın yorumları ve `REVIEW_FINDINGS.md` verilmedi); kodumuzu ve rakiplerin birincil kaynaklarını kendisi okuyup eksik/güçlü yanlarımızı sıraladı.
Rakamlar 2026-09-19'da pub.dev / npm / GitHub API'lerinden alındı. "✅ doğrulandı" = iddiayı kaynak kodumuzda ben de kontrol ettim.

## 1. Çıkış noktası bir çıkmaz sokak

- `electric_sql_flutter_client`: tek sürüm (0.0.1, 2025-08-14), 27 indirme/30 gün, üçüncü taraf, deposu **arşivlenmiş**.
- Eski resmî-olmayan Dart portu `electricsql` 0.8.2 (2024-07): pub.dev'de **discontinued**, deposu arşivli.
- Electric'in bugünkü hâli: Postgres'ten HTTP ile **yalnızca okuma yönünde** "shape" senkronu; yazma yolu yok, Dart istemcisi yok. 2026-08-11'de Databricks'e katıldı; **Electric Cloud kapanıyor**.
- Sonuç: Flutter için Electric bir seçenek değil; mimari referans.

## 2. Mimari aileler ve bizim yerimiz

| Aile | Yazma sınırı | Örnekler |
|---|---|---|
| A. Kendi API'ne outbox / mutasyon kuyruğu | İstemci kuyruğa yazar, senin API'ne tekrar oynatır | **biz**, RxDB replication, WatermelonDB, Brick |
| B. Sunucu-otoriter rebase | Aynı mutator sunucuda yeniden çalışır | Zero, Replicache (arşivlendi), LiveStore, Convex |
| C. Belirli bir DB'nin yönetilen replikasyonu | Servis Postgres/Mongo'yu izler, kısmi görünümü istemci SQLite'a akıtır | PowerSync, Electric, Couchbase Sync Gateway, ObjectBox Sync, Ditto |
| D. CRDT | Birleşme veri tipinin özelliği | Automerge, Yjs, cr-sqlite, Ditto, Jazz |

Biz A ailesindeyiz; ayırt edici yanımız conflict'in sunucuda **tespit** edilip (409) istemcide takılabilir strateji ile **çözülmesi**.

## 3. Kısa liste (Ajan A'nın son sıralaması)

| # | Ürün | Flutter için gerçekçi mi | Bir cümle |
|---|---|---|---|
| 1 | **PowerSync** | Evet — tek ciddi rakip (`powersync` 2.4.0, 154 beğeni, ~30,5k indirme/30g) | Postgres/Mongo/MySQL/SQL Server → istemci SQLite; bucket/Sync Streams ile kısmi senkron + checksum; **conflict çözümü senin backend'inin işi**; web beta; sunucu FSL lisanslı; ücretsiz katman 1 hafta hareketsizlikte kapanıyor |
| 2 | **Ditto** | Evet, ücretliyse (`ditto_live` 5.1.0, ~6,2k indirme/30g) | Tescilli CRDT + P2P mesh; web'de veri sayfa yenilemede kalıcı değil |
| 3 | **ObjectBox Sync** | Evet, web yok | Ticari eklenti, fiyat yayımlanmıyor; 2026-03'te HLC saat + öncelik alanı ile conflict çözümü geldi |
| 4 | **Electric** | Hayır | Bkz. §1 |
| 5 | **Zero (Rocicorp)** | Hayır | GA, çok iyi yazma modeli; ama yalnızca TypeScript ve **offline yazma yok** |
| 6 | **RxDB** | Hayır (Flutter'da deneysel QuickJS köprüsü) | Protokol olarak ikizimiz (checkpoint + conflictHandler); SQLite/OPFS depoları ücretli (99–239 $/ay) |
| 7 | **Brick** | Evet ama duruyor | MIT, REST/GraphQL/Supabase kuyruğu; conflict çözümü yok; 2026-02'den beri insan commit'i yok, PR'ları stale-bot kapatıyor |
| 8 | **Couchbase Lite** (+ cbl-dart) | Kısmen | En olgun protokol (revizyon ağaçları, kanallar); Dart bağlayıcıları topluluk işi, web yok, ticari lisans |

Elenenler (neden): Replicache (arşiv), Triplit (2025-10 Supabase'e katıldı, site 410, fiilen terk), InstantDB (ekip OpenAI'a geçti, bulut 2027-08-31'de kapanıyor), Realm/Atlas Device Sync (2025-09-30'da kapandı), Amplify DataStore (Gen 1, 2027-05-01 EOL — **göç edecek kullanıcı kitlesi bizim modele alışık**), cr-sqlite (2024'ten beri sürüm yok), `drift_crdt` (pub.dev'de kurulamıyor), Isar (sync yok). Not: drift'in yazarı resmî sync yapmayacağını açıkça söylüyor → niş açık.

## 4. Güçlü yanlarımız (Ajan B, savunulabilirliğe göre)

1. **Sahip olduğun backend'e senkron yapan tek ciddi Dart-yerel seçenek.** PowerSync/Electric/Zero belirli veritabanı ister; Ditto/ObjectBox/Couchbase kendi sunucusunu ister; RxDB'nin Flutter yolu deneysel. Bu bir özellik değil mimari nitelik — elimizden alınamaz.
2. **En yakın rakip (Brick) bakımsız kalıyor** ve teknik olarak zayıf: kuyruğu ham `http.Request` saklıyor; 409/422/400/500 alan yazma kuyruktan **silinip teslim edilmiş sayılıyor**; conflict, tombstone, backoff, deneme sınırı yok. Zaman sınırlı bir fırsat.
3. **Hazır conflict stratejileri + alan düzeyinde niyet takibi** (`changedFields` + `autoPreserve`). PowerSync/Zero bunu backend'e bırakıyor, Brick'te yok, Electric'te yazma yok. *Dürüst çerçeve:* RxDB ve Couchbase'de de özel resolver var ("al sana callback"); bizimki hazır stratejiler. README'deki "başka hiçbir Flutter kütüphanesi sunmuyor" ifadesi abartılı.
4. **MIT + servissiz** — telefonda çalışan seçeneklere karşı gerçek fark (RxDB ücretli depolar, PowerSync FSL sunucu, ObjectBox/Ditto tescilli, Couchbase BSL). Electric/Zero/RxDB çekirdeğine karşı fark değil.
5. **Saf Dart, FFI yok, web dahil altı platform.** ObjectBox ve cbl-dart'ta web yok, Brick'te web etiketi yok, PowerSync web beta. *Uyarı:* bizde web çalışıyor ama belgelenmemiş ve CI'da test edilmiyor.
6. **Gözlemlenebilirlik:** 14 mühürlü `SyncEvent`, `DataMergedEvent` alan kökeni, `SyncErrorInfo`; self-hosted PowerSync'te dashboard yok.
7. Yerel FTS5 arama paketi (Couchbase hariç rakiplerde yok; ancak `search_engine` adı pub.dev'de başkasına ait).

## 5. Zayıf yanlarımız (Ajan B, bir benimseyene maliyetine göre)

| # | Eksik | Yapısal mı | Efor | Durum |
|---|---|---|---|---|
| W1 | **Sunucunun tamamını benimseyen yazıyor**; "hangi istemci neyi görebilir" katmanı yok (1250 satırlık sözleşme; örnek backend'de sözleşmenin ortak katmanı ~640 satır, üstüne tablo başına ~160 satır — `example/todo_advanced/backend`, sürüm kontrolü ve kullanıcı kapsamıyla; eski ~490 ölçüsü 2026-09-28'de silinen, sürüm kontrolü yapmayan basit backend'dendi). PowerSync Sync Streams / Couchbase kanalları bunu bildirimsel yapıyor. | Yapısal (hafifletilebilir) | L | — |
| W2 | **İşlemsel tutarlılık yok:** pull sayfa sayfa uygulanıyor, kind'lar paralel; çok tablolu bir sunucu transaction'ı istemcide yırtık görünebiliyor; checkpoint/checksum yok. PowerSync bunu yazılı garanti ediyor. | Yapısal | L | — |
| W3 | **Silmeler 4 yerden kırık:** (1) pull edilen tombstone siliniyor değil **ekleniyor** ✅ doğrulandı (`pull_service.dart:96-108`); (2) `backend-transport.md` tersini söylüyor; (3) `clearData: false` varsayılanıyla hard delete hiçbir yolda yakınsamıyor; (4) `todo_advanced` backend'i tombstone yaymıyor → A cihazındaki silme B'ye ulaşmıyor. | Düzeltilebilir | M | yeni |
| W4 | **Conflict tespiti duvar-saati eşitliği;** `If-Match`/ETag yolu ölü kod ✅ doğrulandı (`_headers(auth)` hiçbir çağrıda `version` almıyor); `lastWriteWins` cihaz saatine bakıyor; `storeDateTimeAsText` için çalışma zamanı koruması yok. | Çoğu düzeltilebilir | M | kısmen biliniyordu (K2-12) |
| W5 | **Yarıda kalan full resync sıfırdan başlıyor** ✅ doğrulandı (`resetAll` pull'dan önce, `setLastFullResync` sonra); full-resync kapısı kind filtresinden önce çalıştığı için tek tuş vuruşunun tetiklediği push-only sync, 7 gün dolduysa tüm tabloları yeniden çekebiliyor. | Düzeltilebilir | M | yeni |
| W6 | **Tek bozuk satır bir kind'ı kalıcı kilitliyor:** `fromJson` satır başına korumasız; cursor ilerlemiyor. Push tarafında dead-letter var, pull tarafında yok. | Düzeltilebilir | S–M | search tarafı biliniyordu (K2-31) |
| W7 | **Aynı satırın 500 offline düzenlemesi = 500 ardışık istek** (varlık başına batch'te tek op; art arda upsert'ler birleştirilmiyor). Aynı maddedeki indeks ve web'de op başına SELECT eleştirileri **bu dalda giderildi** (P1, P2). | Düzeltilebilir | M | yeni (coalescing) |
| W8 | **Token süresi dolunca outbox sessizce tıkanıyor:** push'ta 2xx/404/409 dışı her şey `http.ClientException('Push failed 401')` ✅ doğrulandı → `auth` olarak sınıflanamıyor; 5 denemeden sonra op `take`'ten kalıcı çıkıyor; 401→yenile→tekrar yok. | Düzeltilebilir | S | yeni — **ucuz ve yüksek etkili** |
| W9 | `X-Force-Update` istemci kontrollü bir sürüm-kontrolü baypası (6 stratejinin 4'ü buna dayanıyor). | Yarı yapısal | M | — |
| W10 | **Benimsenme ~0 ve pub.dev bayat:** yayındaki sürüm 0.1.2 (2026-02), repo 0.2.0; `sync_socket_wake_listener` yayımlanmamış; `search_engine` adı alınmış. | — | — | **en ucuz düzeltme: yayınla** |
| W11 | SDK tabanı yalnızca en yeni stable (Dart 3.13 / Flutter 3.47); primary constructor'lar tabanı düşürmeyi engelliyor. | Düzeltilebilir ama maliyetli | S–M | bilinçli karar |
| W12 | "Her backend" iddiası dar: arayüz satır başına `updated_at` + `(updated_at, id)` sırası + kayıtlı 409 varsayıyor; gerçek zamanlı kısım yayımlanmamış bir pakette ve hiçbir örnekte yok. | Düzeltilebilir | M | — |
| W13 | Outbox'ta düzeltilen hassasiyet hatası **cursor tablosunda duruyor** ✅ doğrulandı (`setCursor` ms yazıyor) → µs sunucuda son ms'nin satırları her pull'da yeniden geliyor (kayıp yok, israf var). | Düzeltilebilir | S | yeni |
| W14 | Küçükler: paralel kind'larda `firstError` yanlış kind'a yazılabiliyor; upsert'te `PushNotFound` sessizce ack'leniyor; `dispose()` uçuştaki sync varken `_events`'i kapatıyor; `defaultMerge` docstring'i yaptığını anlatmıyor; kind fan-out sınırsız; `clearSyncableTables` transaction dışında; şifreleme hikâyesi yok; çok geniş public API. | Düzeltilebilir | S'ler | bir kısmı biliniyordu |

## 6. Konumumuzu en çok iyileştirecek 5 değişiklik (Ajan B)

1. **Spesifikasyon değil, referans sunucu yayınla:** tablo-güdümlü (`table, idColumn, updatedAtColumn, tenantColumn`) bir Dart Frog paketi; keyset sayfalama, taban-sürüm kontrolü, idempotency, tombstone ve kiracı filtresi tek konfigürasyondan. `TransportAdapter` değişmez. (W1'i hafifletir)
2. **Silme yaşam döngüsünü uçtan uca düzelt** (W3): `tombstoneMode`, canlı-sorgu yardımcısı, `purgeTombstonesOlderThan`, hard delete'i yakınsayan resync modu, doküman + örnek backend.
3. **Pull yolunu sürdürülebilir ve zehirlenmez yap** (W5, W6): satır başına try/catch + dead-letter; kind bazında resync işaretçisi.
4. **Zaman damgası eşitliği yerine gerçek sürüm belirteci** (W4): mevcut `serverVersion` / `If-Match` iskelesini bağla, `storeDateTimeAsText` için constructor assert'i.
5. **Yayınla ve temel benimsenme işlerini yap** (W10–W12): 0.2.0'ı doğrulanmış yayıncıyla çıkar, wake listener'ı yayınla, `search_engine`'i yeniden adlandır, CI'a tarayıcı işi + web kurulum sayfası ekle; mesaj: *"Brick durduğuna göre bakımı süren, drift-yerel, kendi-backend'ini-getir seçeneği."*

Ajan A'nın ödünç alınabilir fikirleri: RxDB'nin `RESYNC` sinyali ve `awaitInSync()` benzeri beklenebilir ilkeller (S), PowerSync tarzı kind başına checksum (M), yazma checkpoint'leri (M), pull filtreleri/"shape"ler (L), outbox op sürümleme + migrator (M), sunucu-otoriter mutasyon op tipi (L), senkron denetçisi widget'ı (S), ObjectBox tarzı öncelik katmanları (S).

## 7. README / docs'ta düzeltilmesi gerekenler

| Yer | Şu an | Doğrusu |
|---|---|---|
| README:101,115 · comparison.md | PowerSync "230 yıldız" | `powersync.dart` 251, `powersync-service` 383, `powersync-js` 724 |
| README:91,115 | PowerSync drift entegrasyonu "alpha" | `drift_sqlite_async` 0.3.1, beta, ~21k indirme/30g |
| README:115 | PowerSync SQL Server "alpha" | Beta |
| README:115 | Brick "500 yıldız" | 519; asıl bilgi: 2026-02'den beri insan commit'i yok |
| README:115 | sql_crdt "~180 yıldız" | 91 |
| README:87 | "Başka hiçbir Flutter kütüphanesi sunmuyor" | Couchbase Lite (cbl) ve RxDB'de özel resolver var; doğru iddia "hazır stratejiler + alan düzeyi niyet" |
| README:115 | "Web: Evet" (PowerSync "Beta"nın yanında) | Çalışıyor ama belgesiz ve CI'da yok → nitelendir |
| README:115 | "Gerçek zamanlı: manuel / zamanlayıcı" | Wake listener var ama yayımlanmamış ve örneği yok |
| Karşılaştırma tablosu | Firebase, sql_crdt var | RxDB, Electric, Zero, Ditto, Couchbase Lite yok |
| `docs/backend-transport.md:1001` | "deleted_at gelen kayıt yerelden silinir" | **Yanlış** — ekleniyor (W3) |
| `docs/backend-transport.md` (soft delete) | "hard delete full resync'te öğrenilir" | Varsayılan `clearData: false` ile **yanlış** |
| `conflict_resolution.dart:178` | `defaultMerge`: "istemcinin değiştirmediği alanlarda sunucuyu korur" | `changedFields` almıyor; null olmayan her yerel alanı yazıyor |

## 8. Benim notum

- B'nin raporu çalışma ağacını okurken yazıldığı için "`ensureSyncIndexes` yok" tespiti o anda doğruydu; metod artık var ve testli (bu dal).
- İki ajanın kesiştiği en ucuz, en yüksek getirili iş **0.2.0'ı pub.dev'e çıkarmak**: yapılan bütün düzeltmeler şu an kullanıcılara görünmüyor.
- Koda dönük en ucuz/yüksek etkili yeni bulgular: **W8** (401 sınıflaması + kuyruk tıkanması), **W13** (cursor µs), **W3** (tombstone davranışı ↔ doküman çelişkisi). Bunlar `REVIEW_FINDINGS.md`'ye henüz işlenmedi; istersen sıradaki PR'ın kapsamı olur.
