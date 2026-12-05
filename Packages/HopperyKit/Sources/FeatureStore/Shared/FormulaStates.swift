//
//  FormulaStates.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

extension HopperyModel {
    /// Expert mode is on and the catalog is still being rebuilt with the formulae, so an empty list of formulae is
    /// about to fill in and pages show a loading state. A routine refresh of a catalog that already has the formula
    /// statistics doesn't count.
    var isLoadingFormulae: Bool {
        preferences.showCommandLineTools && isRefreshingCatalog && snapshot.analytics[.topFormulae] == nil
    }

    /// The package manager that new formulae install with: the first enabled, installed manager in source priority
    /// order that can install them.
    var storeFormulaInstaller: PackageSource? {
        sources.first { source in
            guard source.isEnabled, let status = managerStatus[source.kind] else { return false }
            return status.isInstalled && (status.supportedKinds.isEmpty || status.supportedKinds.contains(.formula))
        }
    }
}

/// Placeholder rows while the formulae are being added to the catalog (`isLoadingFormulae`).
struct FormulaeLoading: View {
    var body: some View {
        LoadingStateView(String(localized: "Loading formulae…", bundle: #bundle), layout: .list(rows: 5))
    }
}
