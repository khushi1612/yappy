#!/usr/bin/env swift
// Dumps every event the OS knows about in the next 12 hours and flags whether
// Yappy's join-URL detector would pick each one up. Useful when "Upcoming
// meetings" is empty but you swear you have meetings.
//
// Run:   swift Scripts/diagnose-calendar.swift
//
// Will trigger a Calendar permission prompt for Terminal the first time.

import EventKit
import Foundation

let store = EKEventStore()
let sema = DispatchSemaphore(value: 0)
var granted = false

if #available(macOS 14.0, *) {
    Task {
        granted = (try? await store.requestFullAccessToEvents()) ?? false
        sema.signal()
    }
} else {
    store.requestAccess(to: .event) { ok, _ in
        granted = ok; sema.signal()
    }
}
sema.wait()

guard granted else {
    print("❌ Calendar access was denied for this script.")
    print("   System Settings → Privacy & Security → Calendars → enable Terminal, rerun.")
    exit(1)
}

let calendars = store.calendars(for: .event)
print("📅 Calendars known to macOS:")
for c in calendars {
    print("   • \(c.title)  [source: \(c.source.title), type: \(c.source.sourceType.rawValue)]")
}
print("")

let now = Date()
let end = now.addingTimeInterval(12 * 3600)
let pred = store.predicateForEvents(
    withStart: now.addingTimeInterval(-300),
    end: end,
    calendars: nil
)
let events = store.events(matching: pred)

print("Found \(events.count) events in the next 12 hours.\n")

let zoom  = try! NSRegularExpression(pattern: #"https://[\w.-]*zoom\.us/(?:j|my|w)/[^\s>"']+"#, options: .caseInsensitive)
let meet  = try! NSRegularExpression(pattern: #"https://meet\.google\.com/[a-zA-Z0-9-]+"#, options: .caseInsensitive)
let teams = try! NSRegularExpression(pattern: #"https://teams\.microsoft\.com/l/meetup-join/[^\s>"']+"#, options: .caseInsensitive)

func match(_ regex: NSRegularExpression, in s: String) -> String? {
    let r = NSRange(s.startIndex..., in: s)
    guard let m = regex.firstMatch(in: s, options: [], range: r),
          let rr = Range(m.range, in: s) else { return nil }
    return String(s[rr])
}

let dateFmt = DateFormatter()
dateFmt.dateFormat = "MMM d, HH:mm"

for (i, e) in events.enumerated() {
    print("[\(i+1)] \(dateFmt.string(from: e.startDate)) — \(e.title ?? "(untitled)")")
    print("    calendar:  \(e.calendar?.title ?? "?")  (\(e.calendar?.source.title ?? "?"))")
    print("    url:       \(e.url?.absoluteString ?? "—")")
    print("    location:  \(e.location ?? "—")")
    if let n = e.notes {
        let snippet = n.prefix(220).replacingOccurrences(of: "\n", with: " ")
        print("    notes:     \(snippet)\(n.count > 220 ? "…" : "")")
    } else {
        print("    notes:     —")
    }

    let sources = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }
    var detected: String?
    for src in sources {
        if let u = match(meet, in: src)  { detected = "Meet → \(u)"; break }
        if let u = match(zoom, in: src)  { detected = "Zoom → \(u)"; break }
        if let u = match(teams, in: src) { detected = "Teams → \(u)"; break }
    }
    if let detected {
        print("    yappy:     ✅ \(detected)")
    } else {
        print("    yappy:     ❌ no recognizable join URL — would be hidden")
    }
    print("")
}
