import SwiftUI

struct ManualPortfolio: View {
    @ObservedObject var store: LedgerStore
    let rates: DisplayRates?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var exchange = ""
    @State private var issuerNAV = false
    @State private var code = "AUD"
    @State private var selected: Listing?
    @State private var broker = ""
    @State private var date = Date()
    @State private var units = ""
    @State private var amount = ""
    @State private var basis = false
    @State private var lots: [ManualLot] = []
    @State private var readable = false
    @State private var legacy = false
    @State private var problem = ""
    @State private var draft: ManualLot?
    @State private var fetching = false
    @State private var remove: ManualLot?
    @State private var archive: String?

    private func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier:"en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from:date)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                if legacy {
                    Section("Saved brokerage estimate") {
                        Text("Wealth keeps the earlier estimate. Archive it before adding individual lots. Statement history stays intact.")
                        if previous { Button("Swap with previous estimate") { save([],swap:true) } }
                        Button("Archive estimate") { save([], archiveLegacy:true) }
                    }
                } else if let draft {
                    Section("Review holding") {
                        Text("\(draft.symbol) · \(draft.exchange) · \(draft.currency)")
                        Text("\(draft.broker) · \(draft.date)")
                        Text("\(draft.units.formatted()) units · cost \(draft.currency) \(draft.cost.formatted())")
                        Text(valuation(draft))
                        Button("Save holding") { save(lots + [draft]) }
                        Button("Edit") { self.draft = nil }
                    }
                } else if let selected {
                    Section {
                        Button("Change security") { self.selected = nil }
                        TextField("Broker", text:$broker)
                        DatePicker("Purchase date",selection:$date,in:...Date(),displayedComponents:.date)
                        TextField("Units",text:$units).keyboardType(.decimalPad)
                        Picker("Cost",selection:$basis) {
                            Text("Unit price").tag(false)
                            Text("Total cost").tag(true)
                        }.pickerStyle(.segmented)
                        TextField(basis ? "Cost basis" : "Purchase price",text:$amount).keyboardType(.decimalPad)
                        Button(fetching ? "Checking NAV…" : "Review holding") {
                            Task { await review(selected) }
                        }
                    } header: { Text(selected.id) } footer: {
                        Text(selected.hasFeed ? "Checks the public Betashares daily NAV using only the ticker. NAV may differ from the market price." : "Public quote unavailable. Units and cost stay visible and excluded from market totals.")
                    }
                } else {
                    Section("Find a security") {
                        TextField("Ticker or name",text:$query).autocorrectionDisabled()
                        ForEach(Listing.search(query)) { item in
                            Button { selected = item } label: {
                                VStack(alignment:.leading) {
                                    Text(item.id)
                                    Text(item.name).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !query.isEmpty {
                        Section("Other exchange") {
                            TextField("Exchange",text:$exchange)
                            Picker("Quote currency",selection:$code) {
                                ForEach(DisplayRates.codes,id:\.self) { Text($0) }
                            }
                            if Listing.venue(exchange) == "ASX" && code == "AUD" {
                                Toggle("Betashares fund · check public daily NAV by ticker", isOn:$issuerNAV)
                            }
                            Button("Use exact ticker") {
                                let ticker = query.uppercased()
                                let venue = Listing.venue(exchange)
                                guard ticker.range(of:#"^[A-Z0-9][A-Z0-9.-]{0,15}$"#,options:.regularExpression) != nil,
                                      !venue.isEmpty, venue.count <= 32, !ticker.hasSuffix(".AX") else {
                                    problem = "Use the local ticker without .AX and enter its exchange."
                                    return
                                }
                                let issuer = issuerNAV && venue == "ASX" && code == "AUD" ? "Betashares fund" : ""
                                selected = Listing(symbol:ticker,name:issuer,exchange:venue,currency:code)
                            }
                        }
                    }
                    Section("Saved lots") {
                        ForEach(lots) { lot in
                            VStack(alignment:.leading) {
                                Text("\(lot.symbol) · \(lot.exchange) · \(lot.broker)")
                                Text("\(lot.date) · \(lot.units.formatted()) units · cost \(lot.currency) \(lot.cost.formatted())")
                                Text(valuation(lot)).font(.caption)
                                Button("Remove lot",role:.destructive) { remove = lot }
                            }
                        }
                        if lots.isEmpty && archived { Button("Restore archived estimate") { save([],restore:true) } }
                    }
                }
            }
            .onChange(of:query) { _,_ in issuerNAV = false }
            .onChange(of:exchange) { _,_ in issuerNAV = false }
            .onChange(of:code) { _,_ in issuerNAV = false }
            .onChange(of:selected) { _,_ in issuerNAV = false }
            .disabled(fetching || !readable)
            .navigationTitle("Add holding")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .task { load() }
            .alert("Remove this manual lot?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove = nil}}),presenting:remove) { lot in
                Button("Remove",role:.destructive) { save(lots.filter { $0.id != lot.id }) }
            }
            .alert("Check holding",isPresented:Binding(get:{!problem.isEmpty},set:{if !$0 {problem = ""}})) {} message: { Text(problem) }
        }
    }

    private func valuation(_ lot: ManualLot) -> String {
        let cutoff = day(Date().addingTimeInterval(-4 * 86400))
        let quote = lot.price.map { "Betashares daily NAV · \(lot.currency) \($0.formatted()) · \(lot.asOf ?? "") · delayed" + ((lot.asOf ?? "") < cutoff ? " · stale" : "") } ?? "Quote unavailable · excluded from market totals"
        guard lot.currency != "AUD" else { return quote }
        return quote + (lot.fxDate.map { " · Frankfurter \($0)" + ($0 < cutoff ? " · stale" : "") } ?? " · FX unavailable")
    }

    private func review(_ item: Listing) async {
        let name = broker.trimmingCharacters(in:.whitespacesAndNewlines)
        let key = ManualLot.brokerKey(name)
        guard !key.isEmpty, name.count <= 80, let count = ManualLot.number(units), let input = ManualLot.number(amount),
              (basis ? input : count * input) < 1_000_000_000_000 else {
            problem = "Enter a broker and positive units and cost with up to eight decimal places."
            return
        }
        guard !store.ledger.brokerageStatements.contains(where:{ ManualLot.brokerKey($0.accountLabel) == key }) else {
            problem = "Statements already cover this broker. Import its updated statement to avoid double counting."
            return
        }
        var lot = ManualLot(broker:name,symbol:item.symbol,exchange:item.exchange,currency:item.currency,
                            date:day(date),units:count,cost:basis ? input : count * input)
        guard !lots.contains(where:lot.overlaps) else {
            problem = "Same broker, security, date and units already saved. Check the existing lot before adding more."
            return
        }
        lot.convert(rates)
        if item.hasFeed {
            fetching = true
            defer { fetching = false }
            let url = URL(string:"https://www.betashares.com.au/wp-admin/admin-ajax.php?action=fund_nav_csv&ticker=" + item.symbol)!
            if let (data,response) = try? await URLSession.shared.data(for:URLRequest(url:url,timeoutInterval:8)),
               (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2_000_000,
               let nav = item.nav(String(decoding:data,as:UTF8.self),through:day(Date())),
               nav.0 >= lot.date, nav.1 * count < 1_000_000_000_000 {
                lot.asOf = nav.0
                lot.price = nav.1
                lot.source = "Betashares daily NAV"
            }
        }
        draft = lot
    }

    @State private var previous = false
    @State private var archived = false
    private func object() throws -> [String:Any] {
        guard let value = try JSONSerialization.jsonObject(with:Data((archive ?? "{}").utf8)) as? [String:Any] else { throw DashboardError.invalidExport }
        return value
    }

    private func load() {
        archive = store.dashboard.brokerageOverlay
        do {
            let state = try object()
            legacy = state["active"] is [String:Any]
            previous = state["previous"] is [String:Any]
            archived = state["archived"] != nil
            if let rows = state["lots"] {
                lots = try JSONDecoder().decode([ManualLot].self,from:JSONSerialization.data(withJSONObject:rows))
            }
            readable = true
        } catch { problem = "Could not read saved holdings. Existing data unchanged." }
    }

    private func save(_ next: [ManualLot], archiveLegacy: Bool = false, restore: Bool = false, swap: Bool = false) {
        do {
            guard readable, archive == store.dashboard.brokerageOverlay, store.sample == nil, !store.isImporting,
                  !next.contains(where: { lot in
                      store.ledger.brokerageStatements.contains { ManualLot.brokerKey($0.accountLabel) == ManualLot.brokerKey(lot.broker) }
                  }) else {
                problem = "The ledger changed. Reopen Add holding and review again."
                return
            }
            var state = try object()
            if swap {
                let old = state["active"]
                state["active"] = state["previous"]
                state["previous"] = old
            }
            if archiveLegacy { state["archived"] = state.removeValue(forKey:"active") }
            if restore { state["active"] = state.removeValue(forKey:"archived") }
            state["lots"] = try JSONSerialization.jsonObject(with:JSONEncoder().encode(next))
            let data = try JSONSerialization.data(withJSONObject:state)
            _ = try store.updateBrokerageOverlay(String(decoding:data,as:UTF8.self))
            dismiss()
        } catch { problem = "Could not save. Check device storage and reopen Add holding." }
    }
}
