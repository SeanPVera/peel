import PackagePlugin

@main
struct PackageApp: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let gui = try context.tool(named: "PeelDesktop").path
        let root = context.package.directory
        let output = context.pluginWorkDirectory
        let inputs = ["peel.swift", "Packaging/build.sh", "Packaging/Info.plist", "Packaging/prepare.swift"]
        return [.buildCommand(
            displayName: "Assembling peel.app",
            executable: Path("/bin/bash"),
            arguments: [root.string + "/Packaging/build.sh", root.string, gui.string, output.string],
            inputFiles: [gui] + inputs.map { root.appending($0) },
            outputFiles: [output.appending("AppPath.swift")]
        )]
    }
}
