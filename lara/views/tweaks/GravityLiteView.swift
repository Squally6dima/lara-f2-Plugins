//
//  GravityLiteView.swift
//  lara
//
//  Gravity Lite UI. Ported from kolbicz/Cyanide's Gravity Lite (RemoteCall-only
//  port of Julio Verne's Gravity tweak). Uses lara's existing RemoteCall to
//  SpringBoard; it does not modify the home screen grid or icon layout.
//

import SwiftUI
import CoreMotion

final class GravityMotionController {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private var active = false
    private var proc: RemoteCall?
    private var magnitude: Double = 1.0

    func start(proc: RemoteCall, magnitude: Double) {
        stop()
        self.proc = proc
        self.magnitude = magnitude
        active = true

        if manager.isDeviceMotionAvailable {
            manager.deviceMotionUpdateInterval = 0.05
            manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, err in
                guard let self, let motion, err == nil else { return }
                let g = motion.gravity
                let tilt = hypot(g.x, g.y)
                let angle = tilt < 0.14 ? Double.pi / 2 : atan2(-g.y, g.x)
                let eff = self.magnitude * (tilt < 0.14 ? 0.65 : (0.90 + min(tilt, 1.0) * 0.60))
                self.send(angle: angle, magnitude: eff)
            }
        } else if manager.isAccelerometerAvailable {
            manager.accelerometerUpdateInterval = 0.05
            manager.startAccelerometerUpdates(to: queue) { [weak self] data, err in
                guard let self, let data, err == nil else { return }
                let a = data.acceleration
                let tilt = hypot(a.x, a.y)
                let angle = tilt < 0.14 ? Double.pi / 2 : atan2(-a.y, a.x)
                let eff = self.magnitude * (tilt < 0.14 ? 0.65 : (0.90 + min(tilt, 1.2) * 0.50))
                self.send(angle: angle, magnitude: eff)
            }
        }
    }

    private func send(angle: Double, magnitude: Double) {
        guard active, let proc else { return }
        _ = lara_gravitylite_update_angle(proc, angle, magnitude)
    }

    func updateMagnitude(_ value: Double) {
        magnitude = value
    }

    func stop() {
        active = false
        proc = nil
        manager.stopDeviceMotionUpdates()
        manager.stopAccelerometerUpdates()
    }
}

struct GravityLiteView: View {
    @ObservedObject var mgr: laramgr

    @AppStorage("GravityLiteDockEnabled") private var includeDock = true
    @AppStorage("GravityLiteMagnitudePct") private var magnitudePct = 100.0
    @AppStorage("GravityLiteBouncePct") private var bouncePct = 50.0
    @AppStorage("GravityLiteFrictionPct") private var frictionPct = 50.0
    @AppStorage("GravityLiteResistancePct") private var resistancePct = 50.0
    @AppStorage("GravityLiteAngularResistancePct") private var angularResistancePct = 0.0
    @AppStorage("GravityLiteTiltEnabled") private var tiltEnabled = true

    @State private var busy = false
    @State private var motion = GravityMotionController()
    @State private var statusMessage = ""

    private var active: Bool { mgr.gravityliteRunning }

    var body: some View {
        List {
            Section(header: HeaderLabel(text: "Gravity Lite", icon: "arrow.down.circle.fill")) {
                HStack {
                    Text("Status")
                    Spacer()
                    Text(active ? "Active" : "Inactive")
                        .foregroundColor(active ? .green : .secondary)
                        .monospaced()
                }

                if !mgr.rcready {
                    Text("RemoteCall is not initialized. Initialize RemoteCall to SpringBoard first.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                if active {
                    Button("Deactivate") {
                        deactivate()
                    }
                    .disabled(busy)

                    Button("Apply Settings") {
                        activate()
                    }
                    .disabled(busy || !mgr.rcready)
                } else {
                    Button("Activate") {
                        activate()
                    }
                    .disabled(busy || !mgr.rcready)
                }
            }

            Section(
                header: HeaderLabel(text: "Physics", icon: "atom"),
                footer: Text("Gravity Lite uses SpringBoard's UIKit physics on the visible home screen icons. It does not change Lara's home screen grid or icon layout settings.")
            ) {
                Toggle("Include Dock", isOn: $includeDock)

                sliderRow(title: "Gravity strength", value: $magnitudePct, range: 25...300, unit: "%")
                sliderRow(title: "Bounce", value: $bouncePct, range: 0...100, unit: "%")
                sliderRow(title: "Friction", value: $frictionPct, range: 0...100, unit: "%")
                sliderRow(title: "Resistance", value: $resistancePct, range: 0...200, unit: "%")
                sliderRow(title: "Spin resistance", value: $angularResistancePct, range: 0...200, unit: "%")
            }

            Section(header: HeaderLabel(text: "Motion", icon: "gyroscope")) {
                Toggle("Tilt with device motion", isOn: $tiltEnabled)
                    .onChange(of: tiltEnabled) { _ in
                        syncMotion()
                    }
            }

            Section(header: HeaderLabel(text: "Actions", icon: "wrench.and.screwdriver")) {
                Button("Explosion Pulse") {
                    explosion()
                }
                .disabled(busy || !active || !mgr.rcready)

                Button("Restore Icon Layout") {
                    deactivate()
                }
                .disabled(busy || !active)

                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Gravity Lite")
        .onAppear {
            if active { syncMotion() }
        }
        .onDisappear {
            motion.stop()
        }
        .onChange(of: magnitudePct) { _ in
            motion.updateMagnitude(makeConfig().magnitude)
        }
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue))\(unit)")
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: 5)
        }
    }

    private func makeConfig() -> GravityLiteConfig {
        GravityLiteConfig(
            includeDock: includeDock,
            allowsRotation: true,
            magnitude: max(magnitudePct, 1.0) / 45.0,
            bounce: bouncePct / 100.0,
            friction: frictionPct / 100.0,
            resistance: resistancePct / 100.0,
            angularResistance: angularResistancePct / 100.0,
            explosionForce: 7.0
        )
    }

    private func syncMotion() {
        guard active, tiltEnabled, let proc = mgr.sbProc else {
            motion.stop()
            return
        }
        motion.start(proc: proc, magnitude: makeConfig().magnitude)
    }

    private func activate() {
        guard !busy else { return }
        guard let proc = mgr.sbProc else {
            statusMessage = "RemoteCall is not initialized."
            return
        }
        busy = true
        statusMessage = "Starting..."
        let cfg = makeConfig()
        let magnitude = cfg.magnitude
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = lara_gravitylite_apply(proc, cfg)
            DispatchQueue.main.async {
                busy = false
                mgr.gravityliteRunning = ok
                if ok {
                    statusMessage = "Gravity Lite is active."
                    if tiltEnabled {
                        motion.start(proc: proc, magnitude: magnitude)
                    }
                } else {
                    statusMessage = "Gravity Lite did not start. Check the log."
                    motion.stop()
                }
            }
        }
    }

    private func deactivate() {
        guard !busy else { return }
        motion.stop()
        guard let proc = mgr.sbProc else {
            mgr.gravityliteRunning = false
            statusMessage = "Gravity Lite deactivated."
            return
        }
        busy = true
        statusMessage = "Restoring icons..."
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = lara_gravitylite_stop(proc)
            DispatchQueue.main.async {
                busy = false
                mgr.gravityliteRunning = false
                statusMessage = ok ? "Gravity Lite deactivated." : "Gravity Lite restored (no active state)."
            }
        }
    }

    private func explosion() {
        guard !busy, let proc = mgr.sbProc else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = lara_gravitylite_explosion(proc, 7.0)
            DispatchQueue.main.async {
                busy = false
                statusMessage = ok ? "Explosion pulse sent." : "Explosion found no active state."
            }
        }
    }
}
