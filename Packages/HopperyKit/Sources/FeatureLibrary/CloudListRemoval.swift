//
//  CloudListRemoval.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

extension View {
    /// Asks before another Mac's list leaves iCloud, and removes it on yes.
    /// - Parameters:
    ///   - mac: setting it asks; the answer clears it.
    ///   - onRemoved: called after the list was removed.
    func cloudListRemovalAlert(for mac: Binding<MacAppList?>, onRemoved: @escaping () -> Void = {}) -> some View {
        modifier(CloudListRemovalAlert(mac: mac, onRemoved: onRemoved))
    }
}

private struct CloudListRemovalAlert: ViewModifier {
    @Binding var mac: MacAppList?
    let onRemoved: () -> Void

    @EnvironmentModel private var model

    func body(content: Content) -> some View {
        content.alert(
            Text("Remove the List of “\(mac?.name ?? "")” from iCloud?", bundle: #bundle),
            isPresented: Binding(get: { mac != nil }, set: { if !$0 { mac = nil } }),
            presenting: mac
        ) { mac in
            // Confirms what the person chose, so not destructive-styled (red text is unreadable on the glass).
            Button(localized("Remove")) {
                model.removeAppListFromICloud(mac.id)
                onRemoved()
            }
            Button(localized("Cancel"), role: .cancel) {}
        } message: { mac in
            Text("The apps on \(mac.name) stay installed. If Hoppery still runs on that Mac, it adds the list again.", bundle: #bundle)
        }
    }
}
