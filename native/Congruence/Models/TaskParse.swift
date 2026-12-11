import Foundation

/// Lo que se escribe en "Nueva tarea", pasado a datos:
/// "Llamar al contador mañana 10am #casa !" → texto "Llamar al contador",
/// mañana a las 10:00, grupo Casa, importante.
///
/// Si algo no se entiende se deja en el texto: mejor sin fecha que con una
/// equivocada.
struct TaskParse: Equatable {
    var text: String
    var deadline: String?
    var time: String?
    var groupId: String?
    /// "#trabajo" cuando no hay grupo Trabajo: se crea al guardar la tarea.
    var newGroupName: String?
    var important = false
    var someday = false

    /// Hay algo para mostrar debajo del campo.
    var understoodSomething: Bool {
        deadline != nil || time != nil || groupId != nil || newGroupName != nil || important || someday
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
            .lowercased()
    }

    static func parse(_ input: String, groups: [TaskGroup] = [],
                      now: Date = Date(), calendar: Calendar = .current) -> TaskParse {
        let originales = input.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let f = originales.map { fold($0).trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) }
        var usado = Array(repeating: false, count: f.count)
        var r = TaskParse(text: input)

        let hoy = calendar.startOfDay(for: HabitDay.current(now))
        func plus(_ d: Int) -> String { HabitDay.key(calendar.date(byAdding: .day, value: d, to: hoy)!) }
        func at(_ i: Int) -> String? { i >= 0 && i < f.count && !usado[i] ? f[i] : nil }
        func take(_ idx: Int...) { idx.forEach { if $0 >= 0 && $0 < usado.count { usado[$0] = true } } }
        /// Un "el", "para", "este" justo antes de la fecha también se va.
        func takeLead(_ i: Int) {
            var j = i - 1
            while let p = at(j), ["el", "la", "para", "este", "esta", "de"].contains(p) { take(j); j -= 1 }
        }

        // Importante y grupo.
        for i in f.indices {
            if f[i] == "!" || f[i] == "!!" { r.important = true; take(i); continue }
            if f[i].hasPrefix("#"), f[i].count > 1 {
                let buscado = String(f[i].dropFirst())
                if let g = groups.first(where: { fold($0.name) == buscado })
                    ?? groups.first(where: { fold($0.name).hasPrefix(buscado) }) {
                    r.groupId = g.id
                    take(i)
                } else if r.newGroupName == nil, buscado.first?.isLetter == true {
                    // "#1" no es un grupo; "#trabajo" sí, aunque todavía no exista.
                    let nombre = String(originales[i].dropFirst())
                        .trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
                    r.newGroupName = nombre.prefix(1).uppercased() + nombre.dropFirst()
                    take(i)
                }
            }
        }

        // Algún día.
        for i in f.indices where at(i) == "algun" && at(i + 1) == "dia" {
            r.someday = true; take(i, i + 1); takeLead(i)
        }

        // Hora: "10am", "18:30", "9 pm", "10hs", "a las 5".
        let horaRx = try! NSRegularExpression(pattern: #"^(\d{1,2})(?::(\d{2}))?(am|pm|hs|h)?$"#)
        func hora(_ s: String) -> (Int, Int, String?)? {
            let ns = s as NSString
            guard let m = horaRx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            func g(_ n: Int) -> String? { m.range(at: n).location == NSNotFound ? nil : ns.substring(with: m.range(at: n)) }
            guard let h = Int(g(1) ?? ""), let min = Int(g(2) ?? "0"), min < 60 else { return nil }
            return (h, min, g(2) == nil ? g(3) : (g(3) ?? ":"))
        }
        for i in f.indices where r.time == nil {
            guard let s = at(i), let (h0, m, marca0) = hora(s) else { continue }
            var h = h0, marca = marca0, extra: [Int] = []
            if marca == nil, let sig = at(i + 1), ["am", "pm", "hs", "h"].contains(sig) { marca = sig; extra.append(i + 1) }
            let dichoConLas = at(i - 1) == "las" && at(i - 2) == "a"
            guard marca != nil || dichoConLas else { continue }
            if marca == "pm", h < 12 { h += 12 }
            if marca == "am", h == 12 { h = 0 }
            // "a las 5" sin más es de la tarde.
            if marca == nil, dichoConLas, h >= 1, h <= 7 { h += 12 }
            guard h < 24 else { continue }
            r.time = String(format: "%02d:%02d", h, m)
            take(i); extra.forEach { take($0) }
            if dichoConLas { take(i - 1, i - 2) }
        }

        // Fecha.
        let numeros = ["un": 1, "una": 1, "uno": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5,
                       "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10, "quince": 15]
        let dias = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado"]
        let meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
                     "septiembre", "octubre", "noviembre", "diciembre"]
        let hoyDia = calendar.component(.weekday, from: hoy) - 1   // 0 = domingo

        func setDate(_ key: String) { if r.deadline == nil && !r.someday { r.deadline = key } }

        for i in f.indices where r.deadline == nil && !r.someday {
            guard let p = at(i) else { continue }
            if p == "pasado", at(i + 1) == "manana" { setDate(plus(2)); take(i, i + 1); takeLead(i); continue }
            // "mañana" después de "la" o "por la" es la mañana del día, no mañana.
            if p == "manana", at(i - 1) != "la" { setDate(plus(1)); take(i); takeLead(i); continue }
            if p == "hoy" { setDate(plus(0)); take(i); takeLead(i); continue }
            if p == "en" || (p == "dentro" && at(i + 1) == "de") {
                let k = p == "en" ? i + 1 : i + 2
                if let ns = at(k), let n = Int(ns) ?? numeros[ns], let u = at(k + 1) {
                    let ids = Array(i...(k + 1))
                    if u.hasPrefix("dia") { setDate(plus(n)); ids.forEach { take($0) }; continue }
                    if u.hasPrefix("semana") { setDate(plus(7 * n)); ids.forEach { take($0) }; continue }
                }
            }
            if p == "fin", at(i + 1) == "de", at(i + 2) == "mes" {
                let rango = calendar.range(of: .day, in: .month, for: hoy)!
                let c = calendar.dateComponents([.year, .month], from: hoy)
                setDate(HabitDay.key(calendar.date(from: DateComponents(year: c.year, month: c.month, day: rango.count))!))
                take(i, i + 1, i + 2); takeLead(i); continue
            }
            if p == "semana", at(i + 1) == "que", at(i + 2) == "viene" {
                setDate(plus((8 - hoyDia) % 7 == 0 ? 7 : (8 - hoyDia) % 7)); take(i, i + 1, i + 2); takeLead(i); continue
            }
            if p == "proxima", at(i + 1) == "semana" {
                setDate(plus((8 - hoyDia) % 7 == 0 ? 7 : (8 - hoyDia) % 7)); take(i, i + 1); takeLead(i); continue
            }
            if let d = dias.firstIndex(of: p) {
                // "el martes" dicho un martes es el de la semana que viene.
                var faltan = (d - hoyDia + 7) % 7
                if faltan == 0 { faltan = 7 }
                if at(i + 1) == "que", at(i + 2) == "viene" { take(i + 1, i + 2) }
                var lead = i
                if at(i - 1) == "proximo" { take(i - 1); lead = i - 1 }
                setDate(plus(faltan)); take(i); takeLead(lead)
                continue
            }
            // "el 15", "15 de diciembre", "3 dic".
            if let n = Int(p), (1...31).contains(n) {
                var mes: Int?, fin = i
                if at(i + 1) == "de", let s = at(i + 2), s.count >= 3, let m = meses.firstIndex(where: { $0.hasPrefix(s) }) {
                    mes = m + 1; fin = i + 2
                } else if let s = at(i + 1), s.count >= 3, let m = meses.firstIndex(where: { $0.hasPrefix(s) }) {
                    mes = m + 1; fin = i + 1
                }
                guard mes != nil || at(i - 1) == "el" else { continue }
                let c0 = calendar.dateComponents([.year, .month], from: hoy)
                var c = DateComponents(year: c0.year, month: mes ?? c0.month, day: n)
                guard var fecha = calendar.date(from: c),
                      calendar.component(.day, from: fecha) == n else { continue }
                if fecha < hoy {
                    if mes == nil { c.month = (c0.month ?? 1) + 1 } else { c.year = (c0.year ?? 0) + 1 }
                    guard let sig = calendar.date(from: c) else { continue }
                    fecha = sig
                }
                setDate(HabitDay.key(fecha))
                for j in i...fin { take(j) }
                takeLead(i)
            }
        }

        // Una hora sin día es para hoy.
        if r.time != nil, r.deadline == nil, !r.someday { r.deadline = plus(0) }

        var quedan = originales.indices.filter { !usado[$0] }.map { originales[$0] }
        while let ultima = quedan.last, ["para", "el", "la", "de", "a", "y", "este", "esta"].contains(fold(ultima)) {
            quedan.removeLast()
        }
        let texto = quedan.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        r.text = texto.isEmpty ? input.trimmingCharacters(in: .whitespaces) : texto
        return r
    }
}
