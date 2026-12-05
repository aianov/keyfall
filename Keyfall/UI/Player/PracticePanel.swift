import SwiftUI

/// Everything for practice in one place: speed, hands, waiting, repeats, saved moments, metronome, view.
struct PracticePanel: View {
    @Bindable var model: PlayerModel
    var onClose: () -> Void
    var onOpenScore: (() -> Void)?

    @State private var naming: Fragment?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Практика").font(.title2.bold())
                    Spacer()
                    Button { onClose() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                }

                speedCard
                handsCard
                loopCard
                fragmentsCard
                soundCard
                viewCard
                #if os(macOS)
                MacKeysCard(model: model)
                #endif
            }
            .padding(16)
            .toggleStyle(RowSwitch())
        }
        .scrollIndicators(.hidden)
        .alert("Название момента", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Например припев", text: $newName)
            Button("Сохранить") {
                if let f = naming { model.renameFragment(f.id, newName) }
                naming = nil
            }
            Button("Отмена", role: .cancel) { naming = nil }
        }
    }

    private func card<Content: View>(_ title: String, _ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var speedCard: some View {
        card("Скорость", "speedometer") {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.rate.percentText)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .contentTransition(.numericText(value: model.rate))
                    Text("\(Int((model.song.tempo * model.rate).rounded())) ударов в минуту")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button { model.rate = max(0.25, ((model.rate - 0.05) * 100).rounded() / 100) } label: { Image(systemName: "minus") }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                Button { model.rate = min(1.5, ((model.rate + 0.05) * 100).rounded() / 100) } label: { Image(systemName: "plus") }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
            }
            Slider(value: $model.rate, in: 0.25...1.5, step: 0.05)
            HStack(spacing: 6) {
                ForEach([0.5, 0.7, 0.85, 1.0], id: \.self) { r in
                    Button(r.percentText) { withAnimation { model.rate = r } }
                        .buttonStyle(.glass)
                        .tint(abs(model.rate - r) < 0.001 ? Theme.accent : nil)
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            Toggle(isOn: $model.trainer) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Разгон по кругу")
                    Text(model.strictLoop && model.hands != .listen ? "Каждый чистый круг быстрее на 5%, пока не дойдёт до 100%" : "Каждый повтор быстрее на 5%, пока не дойдёт до 100%").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var handsCard: some View {
        card("Кто играет", "hand.raised") {
            Picker("Кто играет", selection: $model.hands) {
                ForEach(HandMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(handsHint).font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: $model.wait) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ждать меня")
                    Text("Ноты стоят, пока не нажмёшь нужные клавиши").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(model.hands == .listen)
            if model.hands != .listen {
                HStack {
                    Label("\(model.hits)", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good)
                    Label("\(model.misses)", systemImage: "xmark.circle.fill").foregroundStyle(Theme.wrong)
                    if let a = model.accuracy { Text("точность \(a)%").foregroundStyle(.secondary) }
                    Spacer()
                    Button("Сбросить") { model.resetScore() }.font(.footnote)
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var handsHint: String {
        switch model.hands {
        case .listen: "Играют обе руки, можно просто слушать и смотреть"
        case .right: "Правая рука молчит и падает контуром, её играешь ты"
        case .left: "Левая рука молчит и падает контуром, её играешь ты"
        case .both: "Играешь всё сам, удобно вместе с «Ждать меня»"
        }
    }

    private var loopCard: some View {
        card("Повтор куска", "repeat") {
            Toggle(isOn: Binding(get: { model.loopOn }, set: { $0 ? model.loopCurrentMeasure() : (model.loopOn = false) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Повторять")
                    Text("Включается на такте, где ты сейчас").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                stepper("С такта", value: Binding(get: { model.loopFrom }, set: { model.setLoopRange(from: $0, to: max($0, model.loopTo)) }))
                stepper("По такт", value: Binding(get: { model.loopTo }, set: { model.setLoopRange(from: min($0, model.loopFrom), to: $0) }))
            }
            HStack(spacing: 8) {
                Button { model.loopCurrentMeasure() } label: { Label("Этот такт", systemImage: "scope") }
                Button { model.loopHere(span: 4) } label: { Label("4 такта отсюда", systemImage: "arrow.right.to.line") }
            }
            .buttonStyle(.glass)
            .font(.system(size: 13, weight: .semibold))
            Button { model.saveFragment() } label: { Label("Сохранить как момент", systemImage: "bookmark.fill") }
                .buttonStyle(.glassProminent)
                .tint(Theme.left)
            Text(Device.isMac ? "Ещё можно зажать такт на ленте с нотами и протянуть мышкой" : "Ещё можно зажать такт на ленте с нотами и протянуть пальцем").font(.caption).foregroundStyle(.secondary)
            Divider().opacity(0.4)
            Toggle(isOn: $model.strictLoop) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Строгий повтор")
                    Text("Любая ошибка возвращает в начало повтора, а разгон считает только чистые круги").font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.strictLoop, model.loopOn, model.cleanPasses > 0 {
                Label("Чисто подряд \(model.cleanPasses) \(ruCount(model.cleanPasses, "раз", "раза", "раз"))", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.good)
            }
        }
    }

    private func stepper(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button { value.wrappedValue = max(1, value.wrappedValue - 1) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                Text("\(value.wrappedValue)").font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit().frame(minWidth: 38)
                Button { value.wrappedValue = min(model.song.measureCount, value.wrappedValue + 1) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var fragmentsCard: some View {
        card("Мои моменты", "bookmark") {
            if model.fragments.isEmpty {
                Text("Сохраняй трудные места и возвращайся к ним одним нажатием").font(.footnote).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(model.fragments) { f in
                        HStack(spacing: 10) {
                            Button { model.useFragment(f) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Theme.left)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(f.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                        Text(fragmentDetail(f)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Menu {
                                Button { newName = f.name; naming = f } label: { Label("Переименовать", systemImage: "pencil") }
                                Button(role: .destructive) {
                                    if let i = model.fragments.firstIndex(of: f) { model.deleteFragments(IndexSet(integer: i)) }
                                } label: { Label("Удалить", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
        }
    }

    private func fragmentDetail(_ f: Fragment) -> String {
        var parts = [f.from == f.to ? "такт \(f.from)" : "такты с \(f.from) по \(f.to)"]
        if f.plays > 0 { parts.append("\(f.plays) \(ruCount(f.plays, "круг", "круга", "кругов"))") }
        if f.bestRate > 0 { parts.append("лучшая скорость \(f.bestRate.percentText)") }
        return parts.joined(separator: ", ")
    }

    private var soundCard: some View {
        card("Звук", "metronome") {
            Toggle("Метроном", isOn: $model.metronome)
            Toggle("Отсчёт перед стартом", isOn: $model.countIn)
            Toggle("Педаль из нот", isOn: $model.autoPedal)
            Toggle("Слышать свои нажатия", isOn: $model.echo)
        }
    }

    private var viewCard: some View {
        card("Вид", "eye") {
            Toggle("Лента с нотами", isOn: $model.showSheet.animation())
            VStack(alignment: .leading, spacing: 6) {
                Text("Видно вперёд на \(Int(model.visibleBeats.rounded())) \(ruCount(Int(model.visibleBeats.rounded()), "долю", "доли", "долей"))").font(.subheadline)
                Slider(value: $model.visibleBeats, in: 2.5...18)
                Text(Device.isMac ? "Ещё можно сводить и разводить пальцы на трекпаде" : "Ещё можно сводить и разводить пальцы на падающих нотах").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Названия нот", selection: $model.noteNames) {
                ForEach(NoteNames.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let onOpenScore {
                Button { onOpenScore() } label: { Label("Открыть ноты целиком", systemImage: "doc.richtext") }
                    .buttonStyle(.glass)
            }
        }
    }
}

/// Label on the left, switch on the right edge, the same on iPhone and Mac.
struct RowSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            Toggle("", isOn: configuration.$isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}
