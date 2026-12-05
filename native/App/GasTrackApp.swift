import SwiftUI
import GasTrackCore
import UIKit

@main
struct GasTrackApp: App {
    @UIApplicationDelegateAdaptor(GasTrackDelegate.self) private var delegate
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Home(model:model, tracking:Tracking.shared)
                .environment(\.calendar, Ledger.calendar)
                .environment(\.timeZone, Ledger.calendar.timeZone)
                .task { await model.refresh() }
                .onChange(of:phase) { _, value in if value == .active { Task { await model.refresh() } } }
        }
    }
}

struct Home: View {
    @ObservedObject var model: Model
    @ObservedObject var tracking: Tracking
    @State private var email = ""
    @State private var password = ""
    @State private var joinCode = ""
    @State private var weekOffset = 0
    @State private var form: Editor?
    @State private var showSettings = false
    @AppStorage("fuel.rate") private var rate = "6.0"
    @AppStorage("fuel.price") private var price = "1.50"

    struct Editor: Identifiable {
        let id = UUID()
        let trip: Trip?
        let isPayment: Bool
    }

    private var week: DateInterval {
        let date = Ledger.calendar.date(byAdding:.weekOfYear,value:weekOffset,to:Date()) ?? Date()
        return Ledger.week(date) ?? DateInterval(start:date,duration:604_800)
    }
    private var weekRows: [Entry] {
        let w = week
        let a = Ledger.day(w.start), b = Ledger.day(w.end)
        return model.rows.filter { $0.entry_date >= a && $0.entry_date < b }
    }
    private var endOfWeek: Date { Ledger.calendar.date(byAdding:.day,value:-1,to:week.end) ?? week.end }
    private func total(_ entries: [Entry], _ kind: String) -> Int {
        entries.filter { $0.kind == kind }.reduce(0) { $0 + $1.cents }
    }
    private func money(_ cents: Int) -> String { (Decimal(cents)/100).formatted(.currency(code:"CAD")) }
    private func km(_ distance: Decimal) -> String { distance.formatted(.number.precision(.fractionLength(0...2))) + " km" }

    var body: some View {
        NavigationStack {
            List {
                if model.session == nil { signIn }
                else if model.family == nil { familySetup }
                else {
                    if !tracking.drafts.isEmpty {
                        Section("Confirm after parking") {
                            ForEach(tracking.drafts.reversed()) { trip in
                                Button {
                                    form = Editor(trip:trip,isPayment:false)
                                } label: {
                                    HStack {
                                        Label(km(Decimal(trip.meters/1000)), systemImage:"car")
                                        Spacer()
                                        Text(trip.started.formatted(date:.abbreviated,time:.shortened))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        VStack(alignment:.leading, spacing:8) {
                            Text("Family balance").font(.subheadline).foregroundStyle(.secondary)
                            Text(money(total(model.rows,"trip") - total(model.rows,"payment")))
                                .font(.system(.largeTitle, design:.rounded,weight:.bold)).monospacedDigit()
                            if model.pendingCount > 0 {
                                Text("\(model.pendingCount) awaiting sync").font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical,5)
                        HStack {
                            Button { weekOffset -= 1 } label: { Image(systemName:"chevron.left") }
                                .accessibilityLabel("Previous week").buttonStyle(.borderless)
                            Spacer()
                            Text("\(week.start.formatted(.dateTime.month(.abbreviated).day())) to \(endOfWeek.formatted(.dateTime.month(.abbreviated).day()))")
                                .font(.subheadline)
                            Spacer()
                            Button { weekOffset += 1 } label: { Image(systemName:"chevron.right") }
                                .accessibilityLabel("Next week").buttonStyle(.borderless).disabled(weekOffset >= 0)
                        }
                        LabeledContent("Distance",value:km(weekRows.compactMap(\.km).reduce(0,+)))
                        LabeledContent("Fuel",value:money(total(weekRows,"trip")))
                        LabeledContent("Payments",value:money(total(weekRows,"payment")))
                        LabeledContent("Week net",value:money(total(weekRows,"trip") - total(weekRows,"payment")))
                    }
                    Section("Trips") {
                        Button("Add trip manually",systemImage:"plus") { form = Editor(trip:nil,isPayment:false) }
                        history("trip")
                    }
                    Section("Payment history") {
                        Button("Record payment",systemImage:"plus") { form = Editor(trip:nil,isPayment:true) }
                        history("payment")
                    }
                    Section("Automatic trips") {
                        LabeledContent("Tracking",value:tracking.driving ? "Trip in progress" : tracking.permission)
                        if !tracking.enabled {
                            Button("Enable background tracking") { tracking.enable() }
                        } else {
                            Button("Turn tracking off") { tracking.disable() }
                            if tracking.permission != "On" {
                                Button("Allow Always / Precise Location") {
                                    if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                }
                            }
                        }
                        if let issue = tracking.issue { Text(issue).font(.footnote) }
                        Text("This phone detects trips. Routes are not saved or shared. Only trips you confirm go to the family ledger.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !model.message.isEmpty {
                    Section { Text(model.message).font(.footnote).textSelection(.enabled) }
                }
                if model.busy { ProgressView().accessibilityLabel("Syncing") }
            }
            .navigationTitle("GasTrack")
            .refreshable { await model.refresh() }
            .toolbar {
                if model.session != nil {
                    ToolbarItem(placement:.topBarTrailing) {
                        Button { showSettings = true } label: { Image(systemName:"gearshape") }
                            .accessibilityLabel("Settings")
                    }
                }
            }
            .sheet(item:$form) { item in
                EntryEditor(trip:item.trip,isPayment:item.isPayment,defaultRate:rate,defaultPrice:price,model:model,tracking:tracking)
            }
            .sheet(isPresented:$showSettings) {
                NavigationStack {
                    Form {
                        if let email = model.session?.user.email { Text(email) }
                        Section("Fuel defaults for this phone") {
                            TextField("L/100 km",text:$rate).keyboardType(.decimalPad)
                            TextField("CAD per litre",text:$price).keyboardType(.decimalPad)
                        }
                        if model.family != nil {
                            Section("Private family invite") {
                                if !model.invite.isEmpty {
                                    ShareLink(item:model.invite) { Label("Share family code",systemImage:"square.and.arrow.up") }
                                }
                                Button("Generate a new invite") { Task { await model.rotateInvite() } }.disabled(model.busy)
                                Text("Share only with the intended person. Making a new code replaces the old one.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button("Sign out",role:.destructive) { model.signOut(); showSettings = false }.disabled(model.busy)
                    }.navigationTitle("Settings")
                        .toolbar { Button("Done") { showSettings = false } }
                }
            }
        }
    }

    private var signIn: some View {
        Section("Your family fuel ledger") {
            Text("Track kilometres and split fuel costs without sharing your route.").foregroundStyle(.secondary)
            TextField("Email",text:$email).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password",text:$password).textContentType(.password)
            Button("Sign in") { access(false) }.disabled(model.busy || email.isEmpty || password.isEmpty)
            Button("Create account") { access(true) }.disabled(model.busy || email.isEmpty || password.count < 8)
        }
    }
    private func access(_ create: Bool) {
        let secret = password; password = ""
        Task { await model.access(email:email,password:secret,signup:create) }
    }
    private var familySetup: some View {
        Section("Family ledger") {
            Button("Create a family ledger") { Task { await model.familyAction(create:true) } }.disabled(model.busy)
            TextField("Private family code",text:$joinCode).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Join family") { Task { await model.familyAction(create:false,code:joinCode) } }.disabled(model.busy || joinCode.isEmpty)
        }
    }
    @ViewBuilder private func history(_ kind: String) -> some View {
        let entries = weekRows.filter { $0.kind == kind }
        if entries.isEmpty { Text("Nothing recorded this week.").foregroundStyle(.secondary) }
        ForEach(entries) { row in
            HStack {
                VStack(alignment:.leading) {
                    Text(row.note.isEmpty ? (kind == "trip" ? "Trip" : "Payment") : row.note)
                    Text(row.entry_date + (row.km.map { " · " + km($0) } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(money(row.cents)).monospacedDigit()
            }
        }
    }
}

struct EntryEditor: View {
    let trip: Trip?
    let isPayment: Bool
    @ObservedObject var model: Model
    @ObservedObject var tracking: Tracking
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var distance: String
    @State private var rate: String
    @State private var price: String
    @State private var payment = ""
    @State private var note = ""
    @State private var discard = false
    @State private var entryID = UUID()

    init(trip: Trip?, isPayment: Bool, defaultRate: String, defaultPrice: String, model: Model, tracking: Tracking) {
        self.trip = trip; self.isPayment = isPayment; self.model = model; self.tracking = tracking
        _day = State(initialValue:trip?.started ?? Date())
        _distance = State(initialValue:trip.map { String(format:"%.2f",$0.meters/1000) } ?? "")
        _rate = State(initialValue:defaultRate)
        _price = State(initialValue:defaultPrice)
    }
    private func number(_ raw: String) -> Decimal? {
        let clean = raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
        guard !clean.isEmpty, clean.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
              clean.filter({ $0 == "." }).count <= 1 else { return nil }
        return Decimal(string:clean, locale:Locale(identifier:"en_US_POSIX"))
    }
    private var entry: PendingEntry? {
        let shortNote = String(String.UnicodeScalarView(note.unicodeScalars.prefix(100)))
        let date = Ledger.day(day)
        if isPayment {
            guard let p = number(payment), p >= 0.01, p <= 100_000 else { return nil }
            return PendingEntry(id:entryID,kind:"payment",entry_date:date,note:shortNote,
                                payment_cents:Ledger.cents(km:p,rate:100,price:1))
        }
        guard let d = number(distance), d >= 0.1, d <= 10_000,
              let r = number(rate), r >= 0.1, r <= 50,
              let p = number(price), p >= 0.01, p <= 10 else { return nil }
        return PendingEntry(id:trip?.id ?? entryID,kind:"trip",entry_date:date,note:shortNote,km:d,rate:r,price:p)
    }
    private var preview: String {
        guard let e = entry, let d = e.km, let r = e.rate, let p = e.price else { return "—" }
        return (Decimal(Ledger.cents(km:d,rate:r,price:p))/100).formatted(.currency(code:"CAD"))
    }
    var body: some View {
        NavigationStack {
            Form {
                if trip != nil {
                    Section { Text("Confirm only if you were the driver. Passenger trips won’t be shared.") }
                }
                DatePicker("Date",selection:$day,displayedComponents:[.date])
                if isPayment {
                    TextField("Amount (CAD)",text:$payment).keyboardType(.decimalPad)
                    Text("This records a payment you already made. It does not send money.").font(.footnote)
                } else {
                    TextField("Distance (km)",text:$distance).keyboardType(.decimalPad)
                    TextField("Vehicle (L/100 km)",text:$rate).keyboardType(.decimalPad)
                    TextField("Fuel price (CAD/L)",text:$price).keyboardType(.decimalPad)
                    LabeledContent("Estimated fuel cost",value:preview)
                }
                TextField("Optional note",text:$note)
                Button(trip != nil ? "I drove. Save trip" : "Save") {
                    guard let entry else { return }
                    Task { await model.add(entry,draftID:trip?.id); dismiss() }
                }.disabled(entry == nil || model.busy)
                if trip != nil { Button("I wasn’t driving. Discard trip",role:.destructive) { discard = true } }
            }
            .navigationTitle(isPayment ? "Record payment" : trip == nil ? "Add trip" : "Confirm trip")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Discard this trip?",isPresented:$discard,titleVisibility:.visible) {
                Button("Discard",role:.destructive) {
                    if let trip { tracking.remove(trip.id) }
                    dismiss()
                }
            }
        }
    }
}
