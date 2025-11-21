# Make sure to backup your profile, just in case that Elgato changes the file format.
# Scroll down to bottom to see example use case.


function Update-Profiles {
    <#
    .SYNOPSIS
    Replaces outputType in all Stream Deck profiles for Elgato's Soundboard plugin.
    
    .DESCRIPTION
    Replaces outputType in all Stream Deck profiles for Elgato's Soundboard plugin.
    
    .PARAMETER Replace
    Changes the "Output" sound device to what you specify.
    
    .NOTES
    General notes
    #>
    [CmdletBinding()]
    param (
        [String]
        $Replace,
        [String]
        $ProfileName = "Default Profile"
    )
    begin {}
    process {
        Get-Profile -Name $ProfileName | ForEach-Object {
            Get-ChildItem -Path "$($_.Path)\*.json" -Recurse | ForEach-Object {
                $Path = $_
                try {
                    $Content = $_ | Get-Content | ConvertFrom-Json
                    $Buttons = $Content.Controllers | Select-Object -ExpandProperty Actions
                    $Names = $Buttons | Get-Member -MemberType NoteProperty -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*,*" } | Select-Object -Property Name -ExpandProperty Name
                    $Names | ForEach-Object {
                        $Name = $_
                        $Buttons.$Name.Settings | ForEach-Object {
                            if ($_.outputType) {
                                $_.outputType = $Replace.ToLower()
                            }
                        }
                    }
                    $Content | ConvertTo-Json -Depth 10 -Compress | Set-Content -Path $_
                }
                catch {
                    "Error: $Path"
                }
            }
        }
    }
    end {}
}

function Get-Profile {

    <#
    .SYNOPSIS
    Gets your Stream Deck profiles
    
    .DESCRIPTION
    Gets your Stream Deck profiles, name and path to profile.
    
    .PARAMETER Name
    Filter to a specific profile, or use a wild card to search for more than one.
    
    .PARAMETER ProfilePath
    If your profiles are not in the default path, then specify that here, else don't use.
    
    .PARAMETER IncludeAuto
    Used to include the auto generated profiles, like Wave Link or Volume Control profiles.
    
    .EXAMPLE
    -Name "OBS"
    
    .EXAMPLE
    -Name "Server*"

    .NOTES
    General notes
    #>

    [CmdletBinding()]
    param (
        [String]
        $Name,
        [String]
        $ProfilePath = "C:\Users\$env:USERNAME\AppData\Roaming\Elgato\StreamDeck\ProfilesV2\",
        [Switch]
        $IncludeAuto
    )

    begin {
        $Manifest = "manifest.json"
    }

    process {
        Get-ChildItem -Path $ProfilePath -Directory | ForEach-Object {
            [PSCustomObject]@{
                Path = $_.FullName
                Json = Get-Item -Path "$ProfilePath\$_\$Manifest" | Get-Content | ConvertFrom-Json
            }
        } | Where-Object {
            # Filters
            if ($PSBoundParameters.ContainsKey("Name")) {
                $_.Json.Name -like "$Name"
            }
            else {
                if ($IncludeAuto -and ($_.Json.InstalledByPluginUUID)) {
                    $true
                }
                elseif (-not $_.Json.InstalledByPluginUUID) {
                    $true
                }
                else {
                    $false
                }
            }
        } | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Json.Name
                Path = $_.Path
            }
        }
    }

    end {}
}

function Set-AudioOutput {
    [CmdletBinding()]
    param (
        [String]
        $ProfileName,
        [string]
        $Output
    )
    begin {}
    process {
        $Device = Get-PnpDevice -Class AudioEndpoint -Status OK |
        Where-Object {
            $_.Name -like $Output
        } |
        Select-Object -First 1
        $Splat = @{
            ProfileName = $ProfileName
            Replace     = "$($Device.DeviceID | Split-Path -Leaf)"
        }
        Update-Profiles @Splat
    }
    end {}
}

function Get-AudioDevices {
    param ()
    Get-PnpDevice -Class AudioEndpoint -Status OK -PresentOnly | Select-Object -Property FriendlyName -ExpandProperty FriendlyName
}

# Example use case:
# I want to change all Soundboard audio Output's to "MUSIC (BRIDGE CAST)"
# Below will use the functions above to do this.
# Use the function Get-AudioDevices to see a list of device names to select from.
# Make sure that the device you use makes sense as an Audio Output Device.


# Get-AudioDevices
# # Change "MUSIC (BRIDGE CAST)" to the device that you wish to use.
# $Device_Name = "MUSIC (BRIDGE CAST)"
# # Change "Default*" to match the name of the profile you wish the make changes to.
# Set-AudioOutput -ProfileName $(Get-Profile -Name "Default*").Name -Output $Device_Name
