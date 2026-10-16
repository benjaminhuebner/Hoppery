//
//  main.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.10.26.
//

import BrewHelper

// HopperyHelper: Hoppery's root daemon (`BackgroundItem.helper`). launchd starts it when Hoppery, HopperyAgent
// or hoppery-askpass connect to its Mach service; it answers only them (see `HelperServer`, `HelperRequests`).
HelperServer.run()
