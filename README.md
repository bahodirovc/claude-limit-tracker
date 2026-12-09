# Claude Limit Tracker (Flutter + Home Screen Widgets)

Claude.ai (Pro / Max) obunangizning **5 soatlik sessiya** va **haftalik (7 kunlik)** limitlarini telefonda hamda **bosh ekran widgetlarida** (Android va iOS) ko'rsatib turadigan ilova.

## Muhim texnik eslatma
Anthropic `claude.ai` obuna limitlari uchun rasmiy ochiq API taqdim etmagan. Shu sababli ilova 2 xil usulda ishlaydi:
1. **Ilova ichidagi brauzer (WebView)**: `claude.ai` ga o'z hisobingiz bilan kirasiz va "Sinxronlash" tugmasini bosasiz.
2. **Session Key (`sessionKey`)**: Cookie qiymatini kiritib, fon rejimida (`workmanager`) har 15 daqiqada avtomatik yangilanishni yoqishingiz mumkin (Cloudflare tekshiruvi chiqsa, WebView orqali yangilanadi).

Ilova birinchi ochilganda **Demo rejimda** ishlaydi, shuning uchun darhol UI va widgetlarni sinab ko'rish mumkin.

## Loyihani ishga tushirish

1. Flutter SDK o'rnatilganligini tekshiring (`flutter doctor`).
2. Loyiha papkasiga kiring va platforma fayllarini generatsiya qiling:
   ```bash
   cd claude_limit_tracker
   flutter create . --org com.example --project-name claude_limit_tracker
   flutter pub get
   ```
   *(Eslatma: `flutter create .` mavjud `lib/`, `android/app/src/main/...` va `ios/` fayllaringizni saqlab qolgan holda yetishmayotgan Gradle/Xcode fayllarini yaratib beradi.)*

### Android widgetni ulash
`android/app/src/main/AndroidManifest.xml` ichidagi `<application>` tegiga quyidagi `<receiver>` ni qo'shing:
```xml
<receiver
    android:name=".ClaudeWidgetProvider"
    android:exported="true">
    <intent-filter>
        <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
    </intent-filter>
    <meta-data
        android:name="android.appwidget.provider"
        android:resource="@xml/claude_widget_info" />
</receiver>
```
Shuningdek `<uses-permission android:name="android.permission.INTERNET" />` ruxsati borligiga ishonch hosil qiling.

### iOS WidgetKit ulash (macOS + Xcode da)
1. Xcode da `ios/Runner.xcworkspace` ni oching.
2. **Runner** targetiga **App Groups** capability qo'shing: `group.com.example.claudelimittracker`.
3. `File -> New -> Target -> Widget Extension` orqali `ClaudeLimitWidget` yarating va `ios/ClaudeLimitWidget/ClaudeLimitWidget.swift` faylini ulang.
4. `ClaudeLimitWidget` targetiga ham xuddi shu **App Group** (`group.com.example.claudelimittracker`) ni qo'shing.

### Ishga tushirish
```bash
flutter run
```
