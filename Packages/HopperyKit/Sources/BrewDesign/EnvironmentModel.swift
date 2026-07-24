//
//  EnvironmentModel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.07.26.
//

import BrewCore
import SwiftUI

/// The app's model for a view: `@EnvironmentModel private var model`.
///
/// The model in the view's environment, else the running app's one model. Don't use
/// `@Environment(HopperyModel.self)`: it traps when the environment has no model, and on macOS 26 views SwiftUI
/// hosts on their own (a toolbar item, a table cell) are briefly without the window's environment.
@propertyWrapper
public struct EnvironmentModel: DynamicProperty {
    @Environment(HopperyModel.self) private var inEnvironment: HopperyModel?

    public init() {}

    public var wrappedValue: HopperyModel {
        if let inEnvironment { return inEnvironment }
        if let model = Self.appModel { return model }
        // A preview or test that didn't set `.environment(model)`.
        fatalError("No HopperyModel in the environment. Add .environment(model) above this view.")
    }

    /// The running app's model, set once at launch. Previews and tests leave it nil and use the environment.
    public static var appModel: HopperyModel?
}
