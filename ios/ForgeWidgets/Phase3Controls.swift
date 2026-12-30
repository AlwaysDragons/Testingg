import AppIntents
import SwiftUI
import WidgetKit

// Control Center / Lock Screen / Action Button controls (iOS 18+). The extension still targets iOS 17;
// these only appear on iOS 18 and later.

@available(iOS 18.0, *)
struct QuickAddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.forge.control.quickadd") {
            ControlWidgetButton(action: OpenForgeScreenIntent(screen: "quickadd")) {
                Label("Quick add", systemImage: "plus")
            }
        }
        .displayName("Quick add")
        .description("Opens Forge's quick add.")
    }
}

@available(iOS 18.0, *)
struct LogWaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.forge.control.water") {
            ControlWidgetButton(action: AddWaterIntent(amountMl: 250)) {
                Label("Log water", systemImage: "drop.fill")
            }
        }
        .displayName("Log water")
        .description("Adds 250 ml of water to today.")
    }
}

@available(iOS 18.0, *)
struct LogExpenseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.forge.control.expense") {
            ControlWidgetButton(action: OpenForgeScreenIntent(screen: "expense")) {
                Label("Log expense", systemImage: "dollarsign.circle")
            }
        }
        .displayName("Log expense")
        .description("Opens Forge to log an expense.")
    }
}

/// Phase 3 widgets, Live Activities and Controls, added to the main bundle with one line
/// (WidgetBundleBuilder takes at most 10 items per block, so they're grouped here).
struct Phase3WidgetBundle: WidgetBundle {
    var body: some Widget {
        TasksWidget()
        NowNextWidget()
        LawnBrosWidget()
        NutritionWidget()
        PayWidget()
        GymWeekWidget()
        BudgetWidget()   // BudgetWidget.swift
        Phase3LockAndLiveBundle().body
    }
}

struct Phase3LockAndLiveBundle: WidgetBundle {
    var body: some Widget {
        TasksLeftWidget()
        WaterRingWidget()
        WorkoutsWeekWidget()
        ShiftLiveActivity()
        LawnJobLiveActivity()
        WorkoutLiveActivity()
        MoreLiveActivitiesBundle().body   // packages, Lawn Bros route day, next event
        Phase3ControlsBundle().body
    }
}

struct Phase3ControlsBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            QuickAddControl()
            LogWaterControl()
            LogExpenseControl()
        }
    }
}
