import LadCore
import AppKit
import CoreBluetooth
import IOBluetooth

/// Speakers and headphones that this Mac already knows. macOS asks for the permission when the list is opened for the first time.
@MainActor
final class Bluetooth: ObservableObject {
    struct Device: Identifiable, Equatable {
        /// The address, written the way Core Audio writes it: `AA-BB-CC-DD-EE-FF`.
        let id: String, name: String
        var isConnected: Bool
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var trouble: String?
    /// The device is there: the sound can go to it.
    var onConnected: (String) -> Void = { _ in }
    private var looking: Task<Void, Never>?

    enum Access { case yes, no, unknown }
    @Published private(set) var access = Bluetooth.allowed

    private static var allowed: Access {
        switch CBCentralManager.authorization {
        case .allowedAlways: .yes
        case .notDetermined: .unknown
        default: .no
        }
    }

    func pretend() {
        access = .yes
        devices = [Device(id: "1", name: "Marshall Emberton", isConnected: true), Device(id: "2", name: "Sony WH-1000XM5", isConnected: false)]
    }

    func watch(_ isOpen: Bool) {
        looking?.cancel()
        guard isOpen else { return }
        access = Self.allowed
        if access == .yes { look(again: true) }
    }

    /// Reading the list is what makes macOS ask.
    func ask() { if access == .no { Permission.openSettings("Privacy_Bluetooth") } else { look(again: true) } }

    private func look(again: Bool) {
        looking?.cancel()
        trouble = nil
        looking = Task { [weak self] in
            while !Task.isCancelled, let self {
                self.look()
                self.access = Self.allowed
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func look() {
        let known = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.deviceClassMajor == kBluetoothDeviceClassMajorAudio }
            .compactMap { device -> Device? in
                guard let address = device.addressString else { return nil }
                return Device(id: address.uppercased(), name: device.name ?? address, isConnected: device.isConnected())
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if known != devices { devices = known }
    }

    func toggle(_ device: Device) {
        guard busy.insert(device.id).inserted else { return }
        trouble = nil
        Task {
            let id = device.id, wasConnected = device.isConnected
            // It waits until the device answers, and that takes seconds.
            let result = await Task.detached { () -> IOReturn in
                guard let device = IOBluetoothDevice(addressString: id) else { return kIOReturnNoDevice }
                return wasConnected ? device.closeConnection() : device.openConnection()
            }.value
            busy.remove(id)
            look()
            if result != kIOReturnSuccess {
                trouble = wasConnected ? t("Не вдалося від’єднати \(device.name)", "Could not disconnect \(device.name)")
                    : t("\(device.name) не відповідає. Перевірте, чи пристрій увімкнений і поруч.", "\(device.name) does not answer. Is it on and near?")
            } else if !wasConnected { onConnected(id) }
        }
    }
}
