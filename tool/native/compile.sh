#!/usr/bin/env bash
# Compiles the Android app classes and runs JVM tests. Does not sign or package an APK.
set -euo pipefail
d="$PWD/build/native"
out=$(mktemp -d "$d/compile.XXXXXXXX")
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter SDK directory}"
: "${PUBLIC_XML:?Set PUBLIC_XML to the resource table exported by apktool}"
mkdir -p "$out"/{classes,dex}
src=android/app/src/main/java/io/github/nahida4479/ripplo
python - "$out" <<'PY'
import os,sys,pathlib,xml.etree.ElementTree as ET
out=pathlib.Path(sys.argv[1])
r=ET.parse(os.environ['PUBLIC_XML'])
with (out/'R.java').open('w') as f:
 print('package io.github.nahida4479.ripplo; public final class R {', file=f)
 for kind in ['string','drawable']:
  print('public static final class '+kind+' {',file=f)
  for a in r.findall('public'):
   if a.get('type')==kind and a.get('name').isidentifier():print('public static final int '+a.get('name')+'='+a.get('id')+';',file=f)
  print('}',file=f)
 print('}',file=f)
PY
android=$d/deps/android-all-16-robolectric-13921718.jar
flutter=$FLUTTER_ROOT/bin/cache/artifacts/engine/android-arm64-release/flutter.jar
libs=$android:$flutter:$(find "$d/deps" -name '*.jar' ! -name 'kotlin-compiler*' ! -name 'r8*' ! -name 'android-all*' ! -name 'ecj*' | paste -sd:)
java -jar "$d/deps/ecj-3.39.0.jar" -1.8 -proc:none -cp "$libs" -d "$out/classes" "$out/R.java" $(find "$src" -name '*.java')
java -Xmx3G -cp "$d/deps/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 1.8 -classpath "$out/classes:$libs" -d "$out/classes" "$src"
python - "$out" <<'PY'
import sys,pathlib,zipfile
out=pathlib.Path(sys.argv[1])
with zipfile.ZipFile(out/'app.jar','w') as z:
 for f in (out/'classes').rglob('*.class'):
  z.write(f,f.relative_to(out/'classes'))
PY
# Match AGP 9.3.1 and minSdk. Robolectric supplies the Android framework
# but does not define java.lang.Object and the rest of the Java runtime.
jdk=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
test -d "$jdk"
java -Xmx3G -cp "$d/deps/r8-9.3.16.jar" com.android.tools.r8.D8 --release --min-api 31 \
  --lib "$jdk" --lib "$android" --classpath "$flutter" --classpath "$d/deps/kotlin-stdlib-2.3.20.jar" \
  --output "$out/dex" "$out/app.jar"

mkdir -p "$out/test"
cat > "$out/Log.java" <<'JAVA'
package android.util;
public class Log { public static int i(String t,String m) {return 0;} public static int w(String t,String m) {return 0;} }
JAVA
java -jar "$d/deps/ecj-3.39.0.jar" -1.8 -proc:none -cp "$android" -d "$out/test" "$out/Log.java"
libs=$out/test:$out/classes:$flutter:$(find "$d/deps" -name '*.jar' ! -name 'kotlin-compiler*' ! -name 'r8*' ! -name 'android-all*' ! -name 'ecj*' | paste -sd:):$android
java -Xmx2G -cp "$d/deps/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 1.8 -Xfriend-paths="$out/classes" -classpath "$libs" -d "$out/test" android/app/src/test/java
tests=android/app/src/test/java
mapfile -d '' -t java_tests < <(find "$tests" -name '*.java' -print0)
if ((${#java_tests[@]})); then
  java -jar "$d/deps/ecj-3.39.0.jar" -1.8 -proc:none -cp "$libs" -d "$out/test" "${java_tests[@]}"
fi
mapfile -t suites < <(find "$tests" \( -name '*Test.kt' -o -name '*Test.java' \) |
  sed -E 's|^android/app/src/test/java/||;s|/|.|g;s/\.(kt|java)$//' | sort -u)
((${#suites[@]} > 0))
java -cp "$libs" org.junit.runner.JUnitCore "${suites[@]}"

echo "DEX: $out/dex/classes.dex"
