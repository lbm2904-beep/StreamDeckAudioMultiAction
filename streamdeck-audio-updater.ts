#!/usr/bin/env bun
import { readdir, readFile, writeFile, stat } from "node:fs/promises";
import { join, resolve, basename } from "node:path";
import { spawn } from "bun";
import { homedir } from "node:os";

// Types
interface StreamDeckProfile {
    Name: string;
    Path: string;
    ManifestPath: string;
}

interface Action {
    ActionID?: string;
    Name?: string;
    Plugin?: { UUID: string; Name?: string };
    UUID?: string;
    Settings?: any;
    Actions?: any[]; // For Multi Actions
    [key: string]: any;
}

interface Manifest {
    Controllers: {
        Actions: { [key: string]: Action };
        [key: string]: any;
    }[];
    [key: string]: any;
}

// Constants

const DEFAULT_PROFILE_PATH = join(homedir(), "/AppData/Roaming/Elgato/StreamDeck/ProfilesV3"); // Based on user context
const PLUGIN_SOUNDBOARD = "com.elgato.streamdeck.soundboard";
const PLUGIN_MULTIACTION = "com.elgato.streamdeck.multiactions";
const UUID_MULTIACTION_ROUTINE = "com.elgato.streamdeck.multiactions.routine";
const UUID_PLAY_AUDIO = "com.elgato.streamdeck.soundboard.playaudio";

// Helper: Parse Arguments
function parseArgs() {
    const args: any = Bun.argv.slice(2);
    const parsed: any = { _: [] };
    for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg.startsWith("--")) {
            const key = arg.slice(2);
            const next = args[i + 1];
            if (next && !next.startsWith("--")) {
                parsed[key] = next;
                i++;
            } else {
                parsed[key] = true;
            }
        } else {
            parsed._.push(arg);
        }
    }
    return parsed;
}

// Helper: List Audio Devices (Windows only via PowerShell)
async function listAudioDevices() {
    console.log("Enumerating audio devices via PowerShell...");
    const cmd = `Get-PnpDevice -Class AudioEndpoint | Select-Object Status, FriendlyName, InstanceId | ConvertTo-Json`;

    const proc = spawn(["powershell", "-Command", cmd], {
        stdout: "pipe",
        stderr: "inherit",
    });

    const output = await new Response(proc.stdout).text();
    try {
        const devices = JSON.parse(output);
        const activeDevices = Array.isArray(devices) ? devices.filter((d: any) => d.Status === "OK") : [devices].filter(d => d.Status === "OK");

        console.log("\nAvailable Audio Output Devices:");
        console.log("--------------------------------");
        activeDevices.forEach((d: any, idx: number) => {
            const instanceIdTrimmed = d.InstanceId.replace('SWD\\MMDEVAPI\\', "").toLowerCase();

            console.log(`[${idx}] ${d.FriendlyName}`);
            console.log(`    ID: ${instanceIdTrimmed}`);
            console.log("");
        });
        return activeDevices;
    } catch (e) {
        console.error("Failed to parse device list:", e);
        return [];
    }
}

// Helper: Get Profiles
async function getProfiles(basePath: string, pattern: string): Promise<StreamDeckProfile[]> {
    const profiles: StreamDeckProfile[] = [];
    try {
        const entries = await readdir(basePath, { withFileTypes: true });
        for (const entry of entries) {
            if (entry.isDirectory()) {
                const manifestPath = join(basePath, entry.name, "manifest.json");
                try {
                    const content = await readFile(manifestPath, "utf-8");
                    const json = JSON.parse(content);
                    const name = json.Name || entry.name;

                    // Simple wildcard matching
                    const regex = new RegExp("^" + pattern.replace(/\*/g, ".*") + "$", "i");
                    if (regex.test(name)) {
                        profiles.push({
                            Name: name,
                            Path: join(basePath, entry.name),
                            ManifestPath: manifestPath
                        });
                    }
                } catch (e) {
                    // Ignore invalid profiles
                }
            }
        }
    } catch (e) {
        console.error(`Error reading profiles from ${basePath}:`, e);
    }
    return profiles;
}

// Helper: Find all manifests recursively in a profile
async function findManifests(dir: string): Promise<string[]> {
    let results: string[] = [];
    const entries = await readdir(dir, { withFileTypes: true });
    for (const entry of entries) {
        const fullPath = join(dir, entry.name);
        if (entry.isDirectory()) {
            results = results.concat(await findManifests(fullPath));
        } else if (entry.name === "manifest.json") {
            results.push(fullPath);
        }
    }
    return results;
}

// Core Logic: Process Actions
function processActions(actionsMap: { [key: string]: Action }, outputIdA: string, outputIdB: string): { changes: number, log: string[] } {
    let changes = 0;
    const log: string[] = [];

    for (const key in actionsMap) {
        const action = actionsMap[key];

        // Case 1: Convert Single Soundboard Action to Multi Action
        if (action && action.Plugin?.UUID === PLUGIN_SOUNDBOARD && action.Settings?.actionType === 1) {
            const originalSettings = action.Settings;

            // Create new Multi Action structure
            const newAction: Action = {
                ActionID: crypto.randomUUID(),
                LinkedTitle: action.LinkedTitle,
                Name: "Multi Action",
                Plugin: { Name: "Multi Action", UUID: PLUGIN_MULTIACTION },
                Settings: {},
                State: action.State,
                States: action.States, // Preserve states (titles, images)
                UUID: UUID_MULTIACTION_ROUTINE,
                Actions: [
                    {
                        Actions: [
                            {
                                ActionID: crypto.randomUUID(),
                                LinkedTitle: true,
                                Name: "Play Audio",
                                Plugin: { Name: "Soundboard", UUID: PLUGIN_SOUNDBOARD },
                                Settings: {
                                    ...originalSettings,
                                    outputType: outputIdA
                                },
                                State: action.State,
                                States: action.States,
                                UUID: UUID_PLAY_AUDIO
                            },
                            {
                                ActionID: crypto.randomUUID(),
                                LinkedTitle: true,
                                Name: "Play Audio",
                                Plugin: { Name: "Soundboard", UUID: PLUGIN_SOUNDBOARD },
                                Settings: {
                                    ...originalSettings,
                                    outputType: outputIdB
                                },
                                State: action.State,
                                States: action.States,
                                UUID: UUID_PLAY_AUDIO
                            }
                        ]
                    },
                    { Actions: [] } // Second state/step usually empty in simple multi-actions
                ]
            };

            actionsMap[key] = newAction;
            changes++;
            log.push(`Converted '${action.Name || key}' to Multi Action.`);
        }
        // Case 2: Update Existing Multi Action
        else if (action && action.Plugin?.UUID === PLUGIN_MULTIACTION && action.UUID === UUID_MULTIACTION_ROUTINE && Array.isArray(action.Actions)) {
            let hasUpdates = false;

            // Iterate through the steps of the multi-action
            for (const step of action.Actions) {
                if (step && Array.isArray(step.Actions)) {
                    for (let i = 0; i < step.Actions.length; i++) {
                        const child = step.Actions[i];
                        if (child.Plugin?.UUID === PLUGIN_SOUNDBOARD) {
                            // Update Output A (first child)
                            if (i === 0 && child.Settings?.outputType !== outputIdA) {
                                console.log("Updating Output A for child action:", child.States[0].Title.replace(/\s+/g, " ") || child.ActionID);
                                child.Settings.outputType = outputIdA;
                                hasUpdates = true;
                            }
                            // Update Output B (second child)
                            else if (i === 1 && child.Settings?.outputType !== outputIdB) {
                                console.log("Updating Output B for child action:", child.States[0].Title.replace(/\s+/g, " ") || child.ActionID);
                                child.Settings.outputType = outputIdB;
                                hasUpdates = true;
                            }
                        }
                    }
                }
            }

            if (hasUpdates) {
                changes++;
                if (action.States[0]?.Title) {
                    const actName = action.States[0].Title.replace(/\s+/g, " ")
                    log.push(`Updated existing Multi Action '${actName}'.`);
                } else {
                    log.push(`Updated existing Multi Action '${action.Name || key}'.`);
                }
            }
        }

        // Recursion for nested folders or other containers (if any)
        // Note: The PS script avoids recursing into MultiActions/Soundboards to avoid loops, 
        // but we should recurse if there are other container types.
        // However, standard Stream Deck structure usually flattens folders into separate profiles or controllers.
        // We'll stick to the top-level iteration for now unless we see a specific container type.
    }

    return { changes, log };
}

// Main Update Function
async function updateProfiles(options: any) {
    const profilePath = options.path || DEFAULT_PROFILE_PATH;
    const pattern = options.profile || "*";
    const outputA = options.outputA;
    const outputB = options.outputB;
    const isPreview = options.preview;

    if (!outputA || !outputB) {
        console.error("Error: You must specify --outputA and --outputB");
        process.exit(1);
    }

    console.log(`Scanning profiles in: ${profilePath}`);
    const profiles = await getProfiles(profilePath, pattern);

    if (profiles.length === 0) {
        console.log("No matching profiles found.");
        return;
    }

    console.log(`Found ${profiles.length} matching profile(s).`);

    for (const profile of profiles) {
        console.log(`\nProcessing Profile: ${profile.Name}`);

        // Find all manifests (profiles can have sub-profiles/folders)
        // The structure is usually Profile/Profiles/{GUID}/manifest.json
        const manifests = await findManifests(join(profile.Path, "Profiles"));

        if (manifests.length === 0) {
            // Check root manifest if no sub-profiles found (unlikely for V2 but possible)
            if (await stat(profile.ManifestPath).then(() => true).catch(() => false)) {
                manifests.push(profile.ManifestPath);
            }
        }

        for (const manifestPath of manifests) {
            try {
                const content = await readFile(manifestPath, "utf-8");
                const json: Manifest = JSON.parse(content);
                let totalChanges = 0;
                const allLogs: string[] = [];

                if (json.Controllers) {
                    for (const controller of json.Controllers) {
                        if (controller.Actions) {
                            const { changes, log } = processActions(controller.Actions, outputA, outputB);
                            totalChanges += changes;
                            allLogs.push(...log);
                        }
                    }
                }

                if (totalChanges > 0) {
                    console.log(`  Manifest: ${manifestPath}`);
                    allLogs.forEach(l => console.log(`    - ${l}`));

                    if (!isPreview) {
                        await writeFile(manifestPath, JSON.stringify(json, null, 4), "utf-8"); // Pretty print
                        console.log(`    -> Saved ${totalChanges} changes.`);
                    } else {
                        console.log(`    -> (Preview) Would save ${totalChanges} changes.`);
                    }
                }
            } catch (e) {
                console.error(`  Error processing ${manifestPath}:`, e);
            }
        }
    }
}

// Main Entry Point
async function main() {
    const args = parseArgs();
    const command = args._[0];

    if (command === "list-devices") {
        await listAudioDevices();
    } else if (command === "update") {
        await updateProfiles(args);
    } else {
        console.log(`
Stream Deck Audio Updater (Bun CLI)

Usage:
  bun run streamdeck-audio-updater.ts list-devices
  bun run streamdeck-audio-updater.ts update --outputA <ID> --outputB <ID> [options]

Options:
  --profile <pattern>   Filter profiles by name (wildcard supported, default: *)
  --path <path>         Path to ProfilesV2 folder
  --preview             Dry run, do not write changes
    `);
    }
}

main().catch(console.error);
