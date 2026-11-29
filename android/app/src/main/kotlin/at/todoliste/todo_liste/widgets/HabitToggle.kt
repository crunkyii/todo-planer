package at.todoliste.todo_liste.widgets

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import at.todoliste.todo_liste.MainActivity
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * Tipp auf eine Gewohnheit im Widget: für heute abhaken (oder wieder öffnen), ohne die App zu öffnen.
 *
 * Das Widget kann die Datenbank der App nicht ändern. Darum passiert zweierlei:
 * 1. Die Zusammenfassung, aus der die Widgets zeichnen, wird sofort angepasst – der Haken ist gleich da.
 * 2. Der Wunsch kommt auf einen Merkzettel. Die App übernimmt ihn in ihre Daten (und den Abgleich
 *    mit anderen Geräten), sobald sie läuft – sofort, wenn sie im Hintergrund noch offen ist.
 */
class HabitToggleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Leer: Zusammenfassung einer älteren App-Version ohne Kennung – dann lieber nichts tun.
        val habitId = intent.getStringExtra(Widgets.EXTRA_HABIT)?.takeIf { it.isNotEmpty() } ?: return
        val app = context.applicationContext
        // Die Zeile zeigt einen anderen Tag als heute (nach Mitternacht noch nicht neu gezeichnet,
        // Uhrzeit oder Zeitzone geändert, Zeile ohne Tag von einer älteren Version): nicht
        // umschalten, sondern erst den richtigen Stand zeigen – sonst träfe der Tipp den falschen Tag.
        val day = intent.getStringExtra(Widgets.EXTRA_HABIT_DAY)
        if (day != WidgetData.todayIso()) {
            Widgets.updateAll(app)
            return
        }
        val before = WidgetData.raw(app)
        if (!HabitToggles.toggle(app, habitId, day)) return
        Widgets.habitToggled(app, before)
        MainActivity.habitsChanged()
    }
}

object HabitToggles {
    private const val PREFS = "widget_actions"
    private const val KEY = "habit_toggles"

    /**
     * Dreht „erledigt“ an [today] für die Gewohnheit um. false, wenn es sie nicht (mehr) gibt oder
     * nichts gespeichert werden konnte. Erst der Merkzettel (die App übernimmt nur ihn), dann die
     * Anzeige: Ein Haken, von dem die App nie erfährt, verschwände sonst beim nächsten Abgleich still.
     */
    // commit() statt apply(): Der Receiver kann gleich danach enden – vorher muss es gespeichert sein.
    @SuppressLint("ApplySharedPref")
    fun toggle(context: Context, habitId: String, today: String): Boolean {
        val (snap, done) = try {
            val snap = JSONObject(WidgetData.raw(context) ?: return false)
            val habits = snap.optJSONArray("habits") ?: return false
            var result: Boolean? = null
            for (i in 0 until habits.length()) {
                val h = habits.getJSONObject(i)
                if (h.optString("id") != habitId) continue
                val old = h.optJSONArray("days") ?: JSONArray()
                val others = (0 until old.length()).map(old::optString).filter { it != today }
                val was = others.size != old.length()
                // Neuester Tag zuerst, wie die App schreibt (home_widgets.dart): Zieht die App den
                // Haken nach, ist das JSON gleich, und Widgets.updateAll muss nicht neu zeichnen.
                val days = JSONArray()
                if (!was) days.put(today)
                others.forEach(days::put)
                h.put("days", days)
                result = !was
                break
            }
            if (result == null) return false
            snap to result
        } catch (e: JSONException) {
            return false
        }
        // Merkzettel: je Gewohnheit und Tag der zuletzt gewünschte Zustand (`d`) samt Zeitpunkt des
        // Tipps (`t`, ms seit 1970) – die App übernimmt ihn nur, wenn kein anderes Gerät die
        // Gewohnheit an diesem Tag später geändert hat.
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val queue = try {
            JSONObject(prefs.getString(KEY, null) ?: "{}")
        } catch (e: JSONException) {
            JSONObject()
        }
        queue.put("$habitId|$today", JSONObject().put("d", done).put("t", System.currentTimeMillis()))
        if (!prefs.edit().putString(KEY, queue.toString()).commit()) return false
        return WidgetData.save(context, snap.toString())
    }

    /**
     * Gibt den Merkzettel an die App, ohne ihn zu leeren: Erst wenn die App ihn gespeichert hat,
     * quittiert sie ihn mit [ack]. Endet sie vorher, holt sie ihn beim nächsten Start noch einmal
     * (das Übernehmen ist idempotent).
     */
    fun peek(context: Context): String? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)

    /**
     * Die App hat [raw] (aus [peek]) gespeichert: genau diese Wünsche streichen. Wurde dieselbe
     * Gewohnheit inzwischen noch einmal angetippt, bleibt der neuere Wunsch stehen.
     */
    // commit() statt apply(): Die App kann gleich danach enden – das Streichen muss vorher gespeichert sein.
    @SuppressLint("ApplySharedPref")
    fun ack(context: Context, raw: String?) {
        if (raw == null) return
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val now = prefs.getString(KEY, null) ?: return
        if (now == raw) {
            prefs.edit().remove(KEY).commit()
            return
        }
        try {
            val done = JSONObject(raw)
            val queue = JSONObject(now)
            for (key in done.keys()) {
                // Als Text vergleichen: Einträge sind Objekte, `==` verglieche nur die Referenz.
                if (queue.has(key) && queue.opt(key).toString() == done.opt(key).toString()) queue.remove(key)
            }
            val edit = prefs.edit()
            if (queue.length() == 0) edit.remove(KEY) else edit.putString(KEY, queue.toString())
            edit.commit()
        } catch (e: JSONException) {
            // Kaputter Merkzettel: Die App konnte ihn ohnehin nicht übernehmen.
            prefs.edit().remove(KEY).commit()
        }
    }
}
