pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Follows time zone changes (timedated, e.g. auto-timezone.py or Settings) so
// clocks update at once: `rev` bumps after each change; clocks read it in
// their bindings, e.g.  text: (TimeZone.rev, Qt.formatDateTime(...)).
Singleton {
    id: root
    property int rev: 0

    Process {
        id: watch
        running: true
        command: ["setpriv", "--pdeathsig", "TERM", "gdbus", "monitor", "--system",
                  "--dest", "org.freedesktop.timedate1", "--object-path", "/org/freedesktop/timedate1"]
        stdout: SplitParser {
            onRead: line => {
                if (!line.includes("Timezone")) return;
                Date.timeZoneUpdated();   // JS dates cache the zone
                root.rev++;
                if (Settings.open) Settings.refresh();
            }
        }
        onExited: restart.start()
    }
    Timer { id: restart; interval: 5000; onTriggered: watch.running = true }
}
