import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        NavigationStack {
            List {
                Section("الترجمة") {
                    NavigationLink { GameSettings(model: model) } label: {
                        Label("اللعبة والقاموس", systemImage: "gamecontroller.fill")
                    }
                    NavigationLink { LookSettings(model: model) } label: {
                        Label("شكل ومكان الترجمة", systemImage: "paintpalette.fill")
                    }
                    NavigationLink { VoiceSettings(model: model) } label: {
                        Label("القراءة الصوتية", systemImage: "speaker.wave.2.fill")
                    }
                }
                Section("الجهاز") {
                    NavigationLink { CheckView(model: model) } label: {
                        Label("شاشة الفحص", systemImage: "stethoscope")
                    }
                    NavigationLink { TVLinkView(model: model) } label: {
                        Label("ربط التلفزيون", systemImage: "tv")
                    }
                    NavigationLink { PS5View() } label: {
                        Label("ربط PS5", systemImage: "gamecontroller")
                    }
                    NavigationLink { CameraSettings(model: model) } label: {
                        Label("الكاميرا ودقة القراءة", systemImage: "camera.fill")
                    }
                    NavigationLink { TVSettings(model: model) } label: {
                        Label("التلفزيون وقياس السرعة", systemImage: "tv.fill")
                    }
                }
            }
            .navigationTitle("الإعدادات")
        }
    }
}

struct GameSettings: View {
    @ObservedObject var model: BarqModel
    @State private var newName = ""

    var body: some View {
        Form {
                Section("اللعبة") {
                    Picker("ملف اللعبة", selection: $model.current) {
                        ForEach(Array(model.profiles.enumerated()), id: \.element.id) { i, p in
                            Text(p.name).tag(i)
                        }
                    }
                    TextField("اسم لعبة جديدة", text: $newName)
                    Button("إضافة") { model.addProfile(newName); newName = "" }
                    Button("حذف اللعبة الحالية", role: .destructive) { model.deleteProfile() }
                    Picker("لغة اللعبة", selection: $model.language) {
                        Text("الإنگليزية").tag("en-US")
                        Text("الفرنسية").tag("fr-FR")
                        Text("الألمانية").tag("de-DE")
                        Text("الإسبانية").tag("es-ES")
                        Text("الإيطالية").tag("it-IT")
                    }
                }
                Section("مربعات الترجمة") {
                    ForEach(0..<3, id: \.self) { slot in
                        Toggle(slotNames[slot], isOn: Binding(
                            get: { model.profile.enabled[slot] },
                            set: { model.profiles[model.current].enabled[slot] = $0 }))
                    }
                }
                Section("قاموس اللعبة (سطر لكل مصطلح: Jason=جيسون)") {
                    TextEditor(text: Binding(
                        get: { model.profile.glossary },
                        set: { model.profiles[model.current].glossary = $0 }))
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                }
        }
        .navigationTitle("اللعبة والقاموس")
    }
}

struct LookSettings: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        Form {
                Section("مكان الترجمة على التلفزيون (اسحبها)") {
                    LayoutEditor(model: model)
                }
                Section("مثل الأفلام") {
                    Button("نمط الأفلام: خلفية سوداء 🎬") { model.cinemaStyle() }
                    Toggle("الترجمة فوق كلام اللعبة مباشرة", isOn: $model.aboveText)
                    Text("تحتاج «معايرة التلفزيون» أولاً، ثم ارسم مربع الحوار ضيقاً حول النص الإنگليزي.")
                        .font(.custom("Cairo", size: 12)).foregroundStyle(.secondary)
                }
                Section("شكل الترجمة") {
                    VStack(alignment: .leading) {
                        Text("حجم الخط: \(Int(model.textSize))")
                        Slider(value: $model.textSize, in: 18...60, step: 1)
                    }
                    ColorPicker("لون الخط", selection: Binding(
                        get: { Color(hex: model.colorHex) },
                        set: { model.colorHex = $0.hex }), supportsOpacity: false)
                    ColorPicker("لون الخلفية", selection: Binding(
                        get: { Color(hex: model.backgroundHex) },
                        set: { model.backgroundHex = $0.hex }), supportsOpacity: false)
                    VStack(alignment: .leading) {
                        Text("عتمة الخلفية")
                        Slider(value: $model.background, in: 0...1)
                    }
                    VStack(alignment: .leading) {
                        Text("استدارة الحواف")
                        Slider(value: $model.corner, in: 0...40)
                    }
                    Toggle("خط عريض", isOn: $model.bold)
                    Toggle("ظل للخط", isOn: $model.shadow)
                    Toggle("عرض النص الأصلي تحت العربي", isOn: $model.showEnglish)
                    Button("إرسال جملة تجريبية") { model.sendTest() }
                }
        }
        .navigationTitle("شكل الترجمة")
    }
}

struct VoiceSettings: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        Form {
                Section("القراءة الصوتية") {
                    Toggle("قراءة الحوار بالعربي", isOn: $model.speak)
                    VStack(alignment: .leading) {
                        Text("سرعة الصوت")
                        Slider(value: $model.speechRate, in: 0.4...0.65)
                    }
                }
        }
        .navigationTitle("الصوت")
    }
}

struct CameraSettings: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        Form {
                Section("الكاميرا") {
                    VStack(alignment: .leading) {
                        Text("التقريب: \(model.zoom, specifier: "%.1f")×")
                        Slider(value: $model.zoom, in: 1...5)
                    }
                    Toggle("تثبيت التركيز", isOn: $model.focusLocked)
                }
                Section("دقة القراءة") {
                    Toggle("تحسين الصورة قبل القراءة", isOn: $model.enhance)
                    Toggle("إخفاء اسم المتكلم", isOn: $model.hideSpeaker)
                }
        }
        .navigationTitle("الكاميرا والقراءة")
    }
}

struct TVSettings: View {
    @ObservedObject var model: BarqModel

    var body: some View {
        Form {
                Section("قياس السرعة (مللي ثانية)") {
                    LabeledContent("قراءة النص", value: "\(model.ocrMs)")
                    LabeledContent("حتى انتهاء الترجمة", value: "\(model.translateMs)")
                    LabeledContent("حتى الظهور على التلفزيون", value: "\(model.totalMs)")
                    Text(model.english).font(.custom("Cairo", size: 13))
                }
                Section {
                    Text(model.status)
                    Button("فصل التلفزيون", role: .destructive) { model.forgetTV() }
                }
        }
        .navigationTitle("التلفزيون")
    }
}

struct HistoryView: View {
    @ObservedObject var model: BarqModel
    @State private var onlyFavorites = false

    var body: some View {
        NavigationStack {
            VStack {
                Picker("العرض", selection: $onlyFavorites) {
                    Text("السجل").tag(false)
                    Text("المفضلة").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                List(onlyFavorites ? model.favorites : model.history) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.arabic)
                            Text(entry.english).font(.custom("Cairo", size: 13)).foregroundStyle(.secondary)
                        }
                        .onTapGesture { model.say(entry.arabic) }
                        Spacer()
                        NavigationLink { LearnView(entry: entry, model: model) } label: {
                            Text("تعلّم").font(.custom("Cairo", size: 13))
                        }
                        .fixedSize()
                        Button { model.toggleFavorite(entry) } label: {
                            Image(systemName: model.isFavorite(entry) ? "star.fill" : "star")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("الحوارات")
            .toolbar {
                ShareLink(item: model.historyText) { Text("مشاركة") }
                Button("مسح السجل") { model.clearHistory() }
            }
        }
    }
}
