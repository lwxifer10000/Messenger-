# Messenger 0.64.5 pentru Android

Versiune de test, cod 6405. Păstrează o copie criptată a conversațiilor și codul de recuperare înainte de actualizare. Pe 0.64.4 poți verifica manual actualizările din Setări. Pentru versiunile mai vechi, descarcă [APK-ul complet](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.64.5/Messenger-v0.64.5.apk) și deschide-l peste aplicația existentă.

## Stabilitate și resurse

- Conversația afișează inițial maximum 50 de mesaje. Butonul pentru mesaje mai vechi extinde lista cu câte 50. Căutarea include istoricul local și poate sări la mesaje mai vechi.
- La citirea istoricului, aplicația încarcă anticipat cel mult 4 MiB de imagini recente per conversație. Poți deschide restul fotografiilor prin atingere. Fișierele video și vocale din istoric se citesc la redare. Metadatele mesajelor rămân disponibile pentru căutare.
- Dacă două ecrane cer simultan același istoric, aplicația efectuează o singură citire. O eroare permite o nouă încercare.
- Am eliminat scanarea periodică suplimentară a rețelei locale pentru stații Meshtastic când LoRa era oprit. Scanările manuale și descoperirea la conectare rămân disponibile.
- Selectarea unei alte stații nu mai moștenește temporizarea de reconectare a stației precedente.

## Compilare și verificare

Codul Kotlin și Java al aplicației este recompilat din surse în classes6.dex, inclusiv criptarea, notificările, actualizările și transporturile. Codul Flutter este compilat pentru ARMv7, ARM64 și x86-64. APK-ul folosește în continuare resurse și biblioteci precompilate din pachetul de bază Ripplo 0.64.0, inclusiv pluginuri terțe. Este semnat cu o cheie de test.

Pentru verificarea separată a codului Android pe Linux sunt necesare Java 21, Flutter, Python 3, Bash, curl, unzip și sha256sum. Rularea din rădăcina proiectului descarcă bibliotecile declarate, verifică sumele și compilează fișierul DEX. Variabila PUBLIC_XML indică tabelul de resurse dintr-o decodare cu Apktool a pachetului de test. Testele JVM folosesc un înlocuitor pentru jurnalul de sistem Android.

```sh
export FLUTTER_ROOT=/cale/catre/flutter
export PUBLIC_XML=/cale/catre/apk-decodificat/res/values/public.xml
bash tool/native/fetch.sh
bash tool/native/compile.sh
```

Scripturile verifică modulul nativ. Pentru compilarea Android standard cu Gradle consultă [README](README.md). Instalarea, redarea media, memoria, autonomia pe telefon și conectarea fizică la stații necesită în continuare probe pe dispozitive.
