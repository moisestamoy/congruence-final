import Foundation

/// Exactamente lo que guarda la columna `habits_data` de `user_data`:
/// `{ habits }` más cualquier cosa que la web agregue después.
///
/// Antes llevaba también `manifesto` (Mi Norte). Lo reemplazaron los Pilares,
/// que viven en `stats_data`; si una copia vieja todavía lo trae, se descarta
/// al leer para que no vuelva a subirse.
struct HabitsDocument: Codable, Hashable {
    var habits: [Habit]
    var extras: [String: JSONValue] = [:]
    /// Hábitos que no se pudieron leer (sin `id`, por ejemplo), tal cual
    /// vinieron. Antes uno solo frenaba toda la sincronización; ahora se
    /// apartan y se vuelven a escribir intactos.
    var unreadable: [JSONValue] = []

    init(habits: [Habit]) {
        self.habits = habits
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var leidos: [Habit] = []
        if c.contains(AnyKey("habits")), (try? c.decodeNil(forKey: AnyKey("habits"))) != true {
            var lista = try c.nestedUnkeyedContainer(forKey: AnyKey("habits"))
            while !lista.isAtEnd {
                // Un intento fallido no avanza la lista: el mismo elemento se
                // vuelve a leer, ahora como JSON crudo.
                if let h = try? lista.decode(Habit.self) {
                    leidos.append(h)
                } else {
                    unreadable.append(try lista.decode(JSONValue.self))
                }
            }
        }
        habits = leidos
        extras = try c.extras(excluding: ["habits", "manifesto"])
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        var lista = c.nestedUnkeyedContainer(forKey: AnyKey("habits"))
        for h in habits { try lista.encode(h) }
        for crudo in unreadable { try lista.encode(crudo) }
        try c.encodeExtras(extras)
    }
}
