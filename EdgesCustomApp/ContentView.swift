import SwiftUI

struct Holiday: Codable, Identifiable {
    var id: String { date }
    let date: String
    let name: String
}

struct RotaDay: Identifiable {
    let date: Date
    let status: String
    let shift: String
    var id: Date { date }
}

struct ContentView: View {
    @State private var selectedMonth = 11
    @State private var selectedYear = 2026
    @State private var holidayDate = Date()
    @State private var holidayName = ""
    @State private var holidays: [Holiday] = []
    private let calendar = Calendar(identifier: .gregorian)
    private let months = Calendar.current.monthSymbols
    private let anchor = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 10))!

    private var days: [RotaDay] {
        guard let start = calendar.date(from: DateComponents(year: selectedYear, month: selectedMonth, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: start) else { return [] }
        return range.compactMap { day in
            guard let date = calendar.date(from: DateComponents(year: selectedYear, month: selectedMonth, day: day)) else { return nil }
            let difference = calendar.dateComponents([.day], from: anchor, to: date).day ?? 0
            let cycle = ((difference % 16) + 16) % 16
            var status = "Off"
            var shift = "⚫ Off"
            if cycle < 4 { status = "Work"; shift = "🟢 Day Shift (7:30 AM)" }
            else if (8...11).contains(cycle) { status = "Work"; shift = "🟣 Night Shift (7:30 PM)" }
            if let holiday = holidays.first(where: { $0.date == key(date) }) {
                status = "Holiday"; shift = "🟠 " + holiday.name
            }
            return RotaDay(date: date, status: status, shift: shift)
        }
    }

    private var nextShift: RotaDay? { days.first { $0.status == "Work" } }
    private var remaining: Int { max(0, 23 - holidays.count) }
    private func key(_ date: Date) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"; return f.string(from: date)
    }
    private func label(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))
    }
    private func save() {
        if let data = try? JSONEncoder().encode(holidays) { UserDefaults.standard.set(data, forKey: "savedHolidays") }
    }
    private func load() {
        if let data = UserDefaults.standard.data(forKey: "savedHolidays"),
           let saved = try? JSONDecoder().decode([Holiday].self, from: data) { holidays = saved }
    }
    private func addHoliday() {
        let new = Holiday(date: key(holidayDate), name: holidayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Annual Leave" : holidayName)
        holidays.removeAll { $0.date == new.date }
        holidays.append(new)
        holidays.sort { $0.date < $1.date }
        holidayName = ""
        save()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    card {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Edges Custom App").font(.title2.bold())
                            Text("Designed by Harry Phillips").font(.caption).foregroundStyle(.secondary)
                            Text("4 Days • 4 Off • 4 Nights • 4 Off").foregroundStyle(.secondary)
                        }
                    }
                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Next Shift").font(.headline)
                            if let shift = nextShift {
                                Text(shift.shift).fontWeight(.medium)
                                Text(label(shift.date)).font(.subheadline).foregroundStyle(.secondary)
                            } else { Text("No work shifts in selected month").foregroundStyle(.secondary) }
                        }
                    }
                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Date Selection").font(.headline)
                            Button("Today") {
                                selectedMonth = calendar.component(.month, from: .now)
                                selectedYear = calendar.component(.year, from: .now)
                            }.buttonStyle(.borderedProminent)
                            HStack {
                                Picker("Month", selection: $selectedMonth) {
                                    ForEach(1...12, id: \.self) { m in Text(months[m - 1]).tag(m) }
                                }
                                Picker("Year", selection: $selectedYear) {
                                    ForEach(2026...2045, id: \.self) { y in Text(String(y)).tag(y) }
                                }
                            }.pickerStyle(.menu)
                        }
                    }
                    card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(months[selectedMonth - 1]) \(String(selectedYear)) Shift Pattern").font(.headline)
                            ForEach(days) { day in
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(label(day.date)).font(.subheadline)
                                        Text(day.shift).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    Text(day.status).font(.caption.bold())
                                        .foregroundStyle(day.status == "Holiday" ? .orange : day.status == "Work" ? .green : .secondary)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Calendar & Holidays").font(.headline)
                            DatePicker("Holiday date", selection: $holidayDate, displayedComponents: .date)
                            TextField("Holiday name", text: $holidayName).textFieldStyle(.roundedBorder)
                            Button(action: addHoliday) {
                                Text("Add Holiday").frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent)
                            if !holidays.isEmpty {
                                Text("Booked Holidays").font(.subheadline.bold())
                                ForEach(holidays) { holiday in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(holiday.name)
                                            Text(holiday.date).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(role: .destructive) {
                                            holidays.removeAll { $0.id == holiday.id }; save()
                                        } label: { Image(systemName: "trash") }
                                        .accessibilityLabel("Remove \(holiday.name) on \(holiday.date)")
                                    }
                                }
                            }
                        }
                    }
                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Holiday Entitlement").font(.headline)
                            row("Annual Entitlement", "23 Days")
                            row("Booked", "\(holidays.count) Days")
                            row("Remaining", "\(remaining) Days")
                        }
                    }
                }.padding()
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: load)
        }
    }
    private func row(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).fontWeight(.medium) }
    }
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading)
            .padding(20).background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 24))
    }
}
