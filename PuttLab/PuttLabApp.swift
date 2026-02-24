//
//  PuttLabApp.swift
//  PuttLab
//
//  Created by Ryan Mathews on 2/24/26.
//

import SwiftUI
import CoreData

@main
struct PuttLabApp: App {
    let persistenceController = PersistenceController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
        }
    }
}
