import SwiftUI

@main
struct ISSSkyTrackerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear { model.start() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.tab) {
            SkyView()
                .tabItem { Label("Sky", systemImage: "camera.viewfinder") }
                .tag(AppModel.Tab.sky)
            PassListView()
                .tabItem { Label("ISS", image: "satellite") }
                .tag(AppModel.Tab.passes)
            MeteorsView()
                .tabItem { Label("Meteors", systemImage: "sparkles") }
                .tag(AppModel.Tab.meteors)
            MoonView()
                .tabItem { Label("Moon & Planets", systemImage: "moon.stars.fill") }
                .tag(AppModel.Tab.moon)
            LaunchesView()
                .tabItem { Label("Launches", image: "rocket") }
                .tag(AppModel.Tab.launches)
        }
        .tint(.yellow)
    }
}
