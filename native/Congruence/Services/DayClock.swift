import Foundation
import Observation

/// El día que es, para toda la app.
///
/// Las pantallas guardaban "hoy" al abrirse y no lo volvían a mirar: una Mac
/// que quedaba abierta de noche seguía mostrando ayer, y lo que marcabas a la
/// mañana caía en el día anterior. Acá hay un solo reloj: cambia cuando pasa
/// la medianoche o las 5 (que es cuando arranca el día de hábitos), y quien lo
/// lee en su `body` se vuelve a dibujar solo.
@Observable
final class DayClock {
    static let shared = DayClock()

    /// El día de hábitos (`yyyy-MM-dd`, con el corte de las 5 de la mañana).
    private(set) var habitDay: String
    /// El día del calendario, el de las tareas y las finanzas.
    private(set) var calendarDay: String

    /// Cambia con cualquiera de los dos. Leerlo en un `body` alcanza para que
    /// esa pantalla se entere del cambio de día.
    var stamp: String { habitDay + "|" + calendarDay }

    /// Para lo que no es una pantalla (recordatorios, el hábito del Diario).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let ahora = Date()
        habitDay = HabitDay.key(HabitDay.current(ahora))
        calendarDay = HabitDay.key(ahora)
        // El sistema avisa al cambiar el día (también si cambia la zona
        // horaria o la hora a mano); el corte de las 5 lo pone el reloj.
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in self?.check() })
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in self?.check() })
        arm(from: ahora)
    }

    /// Mira la hora y, si el día cambió, lo publica. Barato: se puede llamar
    /// cada vez que la app vuelve al frente.
    func check(now: Date = Date()) {
        let habito = HabitDay.key(HabitDay.current(now))
        let calendario = HabitDay.key(now)
        let cambio = habito != habitDay || calendario != calendarDay
        if habito != habitDay { habitDay = habito }
        if calendario != calendarDay { calendarDay = calendario }
        arm(from: now)
        if cambio { onChange?() }
    }

    /// El próximo corte: la medianoche o las 5, lo que venga antes.
    static func nextBoundary(after now: Date, calendar: Calendar = .current) -> Date {
        let medianoche = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0),
                                           matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        let cinco = calendar.nextDate(after: now, matching: DateComponents(hour: 5, minute: 0, second: 0),
                                      matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        return min(medianoche, cinco)
    }

    private func arm(from now: Date) {
        timer?.invalidate()
        // Un segundo de margen: que al despertar ya sea el día nuevo.
        let cuando = Self.nextBoundary(after: now).addingTimeInterval(1)
        let t = Timer(fire: cuando, interval: 0, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
