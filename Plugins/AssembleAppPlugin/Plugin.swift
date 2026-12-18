import Foundation
import PackagePlugin

@main
struct AssembleAppPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let guiTool = try context.tool(named: "Peel")
        let repoRoot = context.package.directory
        let scriptPath = repoRoot.appending("scripts", "assemble-app.sh")
        let peelSwiftPath = repoRoot.appending("peel.swift")
        let infoPlistPath = repoRoot.appending("Resources", "Info.plist")
        let iconScriptPath = repoRoot.appending("scripts", "generate-icon.swift")

        let workDir = context.pluginWorkDirectory
        let appDir = workDir.appending("Peel.app")
        let generatedSwift = workDir.appending("BundledApp.swift")

        return [
            .buildCommand(
                displayName: "Assemble Peel.app bundle with embedded peel CLI",
                executable: Path("/bin/zsh"),
                arguments: [
                    scriptPath.string,
                    guiTool.path.string,
                    peelSwiftPath.string,
                    infoPlistPath.string,
                    iconScriptPath.string,
                    appDir.string,
                    generatedSwift.string,
                    workDir.string
                ],
                inputFiles: [
                    guiTool.path,
                    scriptPath,
                    peelSwiftPath,
                    infoPlistPath,
                    iconScriptPath
                ],
                outputFiles: [
                    generatedSwift
                ]
            )
        ]
    }
}
