# Ortak hedeflerimiz

Günlük rutinleri ve haftalık hedefleri birlikte takip etmek için telefona kurulabilen bir web uygulaması (PWA).

- Haftalık program: her gün için süreli görevler, kişi kişi işaretleme
- Haftalık hedefler: haftada kaç kez yapılacağı, önceki haftalar ve üst üste seri
- Büyük hedefler: birikim gibi uzun vadeli hedeflerde ilerleme
- Grup kodu: her grup kendi verisini görür; üyeler aynı kodla bağlanır
- İnternetsiz açılır (son kaydedilen veriler gösterilir)

## Kurulum (telefonda)
Uygulama bağlantısını açın, tarayıcı menüsünden **Ana ekrana ekle** deyin.

## Teknik
- Sade HTML/JS, derleme adımı yok. GitHub Pages ile yayınlanır.
- Ortak veri: Supabase (anonim giriş + `supabase/schema.sql`). Ayarlar `config.js` içinde.
  `config.js` boşsa veriler yalnızca o cihazda (localStorage) tutulur.
