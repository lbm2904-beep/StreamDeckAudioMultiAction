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
        [String]$Name,
        [String]$ProfilePath = "C:\Users\$env:USERNAME\AppData\Roaming\Elgato\StreamDeck\ProfilesV2\",
        [Switch]$IncludeAuto
    )
		
    begin {
        $Manifest = "manifest.json"
    }
		
    process {
        Get-ChildItem -Path $ProfilePath -Directory | ForEach-Object {
            [PSCustomObject]@{
                Path = $_.FullName
                Json = Get-Item -Path "$_\$Manifest" | Get-Content | ConvertFrom-Json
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
		
    end { }
}

function Get-SoundDevices {
    Get-PnpDevice -Class AudioEndpoint |
        Select-Object Status, FriendlyName, InstanceId
}


function Update-SoundboardOutputs {
    param(
      [string] $ProfileNamePattern = "Default*",
      [string] $OutputIdA,
      [string] $OutputIdB,
      [switch] $Preview
    )

    # Initialize result list to collect summaries
    $resultList = @()

    # get matching profiles (Get-Profile expects -Name)
    $profiles = Get-Profile -Name $ProfileNamePattern

    foreach ($prof in $profiles) {
      Write-Host "Processing profile: $($prof.Name) at $($prof.Path)"

      # Find all manifest.json files under the profile folder (handles .sdProfile/Profiles/{guid}/manifest.json)
      $manifests = Get-ChildItem -Path (Join-Path -Path $prof.Path -ChildPath Profiles) -Filter 'manifest.json' -Recurse -File -ErrorAction SilentlyContinue
      if (-not $manifests) {
        Write-Warning "No manifest.json files found under profile path $($prof.Path)"
        continue
      }

      Write-Host " Found $($manifests.Count) manifest(s) to process."

      foreach ($mf in $manifests) {
        $manifestPath = $mf.FullName
        Write-Host " Processing manifest: $manifestPath"
        $json = Get-Content -Path $manifestPath | ConvertFrom-Json

        # tracking changes for preview
        $changesCount = 0
        $changesList = @()

        # Process Controllers → Actions
        function ProcessActions($actions) {
          foreach ($prop in $actions.PSObject.Properties.Name) {
            $act = $actions.$prop
            
            # Case 1: Convert single soundboard action to multi-action
            if ($act.Plugin -and $act.Plugin.UUID -eq "com.elgato.streamdeck.soundboard") {
              if ($act.Settings.actionType -eq 1) {
                # build new multi-action
                $new = @{
                  ActionID = [guid]::NewGuid().ToString()
                  LinkedTitle = $act.LinkedTitle
                  Name = $act.Name
                  Plugin = @{ Name = "Multi Action"; UUID = "com.elgato.streamdeck.multiactions" }
                  Settings = @{}
                  State = $act.State
                  States = $act.States
                  UUID = "com.elgato.streamdeck.multiactions.routine"
                  Actions = @(
                    @{   # Child A
                      ActionID = [guid]::NewGuid().ToString()
                      LinkedTitle = $true
                      Name = "Play Audio"
                      Plugin = @{ Name = "Soundboard"; UUID = "com.elgato.streamdeck.soundboard" }
                      Settings = @{
                        actionType = $act.Settings.actionType
                        fadeLen = $act.Settings.fadeLen
                        fadeType = $act.Settings.fadeType
                        outputType = $OutputIdA
                        path = $act.Settings.path
                        volume = $act.Settings.volume
                      }
                      State = $act.State
                      States = $act.States
                      UUID = "com.elgato.streamdeck.soundboard.playaudio"
                    },
                    @{   # Child B
                      ActionID = [guid]::NewGuid().ToString()
                      LinkedTitle = $true
                      Name = "Play Audio"
                      Plugin = @{ Name = "Soundboard"; UUID = "com.elgato.streamdeck.soundboard" }
                      Settings = @{
                        actionType = $act.Settings.actionType
                        fadeLen = $act.Settings.fadeLen
                        fadeType = $act.Settings.fadeType
                        outputType = $OutputIdB
                        path = $act.Settings.path
                        volume = $act.Settings.volume
                      }
                      State = $act.State
                      States = $act.States
                      UUID = "com.elgato.streamdeck.soundboard.playaudio"
                    }
                  )
                }

                $actions.$prop = $new
                $changesCount++
                $changesList += $prop
                Write-Host "    Converted action '$($act.Name)' to multi-action with 2 outputs."
              }
            }
            # Case 2: Update existing multi-actions with soundboard children
            elseif ($act.Plugin -and $act.Plugin.UUID -eq "com.elgato.streamdeck.multiactions" -and $act.UUID -eq "com.elgato.streamdeck.multiactions.routine" -and $act.Actions) {
              # Check if this multi-action has soundboard children
              $hasChanges = $false
              
              # Update all soundboard play actions in the multi-action
              if ($act.Actions -is [array]) {
                for ($i = 0; $i -lt $act.Actions.Count; $i++) {
                  if ($act.Actions[$i].Actions -is [array]) {
                    for ($j = 0; $j -lt $act.Actions[$i].Actions.Count; $j++) {
                      $child = $act.Actions[$i].Actions[$j]
                      if ($child.Plugin -and $child.Plugin.UUID -eq "com.elgato.streamdeck.soundboard") {
                        # Update the outputType
                        if ($j -eq 0 -and $child.Settings.outputType -ne $OutputIdA) {
                          $child.Settings.outputType = $OutputIdA
                          $hasChanges = $true
                        }
                        elseif ($j -eq 1 -and $child.Settings.outputType -ne $OutputIdB) {
                          $child.Settings.outputType = $OutputIdB
                          $hasChanges = $true
                        }
                      }
                    }
                  }
                }
              }
              
              if ($hasChanges) {
                $changesCount++
                $changesList += $prop
                Write-Host "    Updated existing multi-action '$($act.Name)' with new output devices."
              }
            }

            # Only recurse into nested actions if this is NOT a multi-action or soundboard action
            # (avoid infinite recursion and SyncRoot issues from modifying nested collections)
            if ($actions.$prop.Actions -and $actions.$prop.Plugin.UUID -ne "com.elgato.streamdeck.multiactions" -and $actions.$prop.Plugin.UUID -ne "com.elgato.streamdeck.soundboard") {
              ProcessActions $actions.$prop.Actions
            }
          }
        }

        Write-Host "  Processing Controllers and Actions..."¨
        Write-Host "  Found $($json.Controllers.Count) controller(s)."

        foreach ($ctrl in $json.Controllers) {
          if ($ctrl.Actions) {
            Write-Host "   Processing $($ctrl.Actions.PSObject.Properties.Name.Count) action(s)..."
            ProcessActions $ctrl.Actions
          }
        }

        if ($changesCount -gt 0) {
          if ($Preview) {
            $resultList += [PSCustomObject]@{
              Manifest = $manifestPath
              Changes = $changesCount
              Actions = $changesList
            }
            Write-Host " → (Preview) $changesCount change(s) in $manifestPath"
          }
          else {
            # write back JSON to the manifest file we processed
            $json | ConvertTo-Json -Depth 50 | Set-Content -Path $manifestPath -Encoding UTF8
            Write-Host " → Updated manifest at $manifestPath"
            $resultList += [PSCustomObject]@{
              Manifest = $manifestPath
              Changes = $changesCount
              Actions = $changesList
            }
          }
        }
      }
    }

    Write-Host "Done updating profiles."

    # return result summary so caller (UI) can display preview or results
    return $resultList
}

### === WinForms UI ===

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Show-UpdateForm {
  [System.Windows.Forms.Application]::EnableVisualStyles()

  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'Stream Deck Soundboard — Make Multi-Action with 2 Outputs'
  $form.Size = New-Object System.Drawing.Size(740,250)
  $form.StartPosition = 'CenterScreen'

  $lblInfo = New-Object System.Windows.Forms.Label
  $lblInfo.AutoSize = $true
  $lblInfo.Location = New-Object System.Drawing.Point(12,12)
  $lblInfo.Text = 'Select two audio outputs and a Profile name (supports wildcards). Click Update to convert soundboard actions into multi-actions.'
  $form.Controls.Add($lblInfo)

  $lblOutputA = New-Object System.Windows.Forms.Label
  $lblOutputA.Location = New-Object System.Drawing.Point(12,40)
  $lblOutputA.AutoSize = $true
  $lblOutputA.Text = 'Output A:'
  $form.Controls.Add($lblOutputA)

  $cbOutputA = New-Object System.Windows.Forms.ComboBox
  $cbOutputA.Location = New-Object System.Drawing.Point(80,36)
  $cbOutputA.Size = New-Object System.Drawing.Size(520,21)
  $cbOutputA.DropDownStyle = 'DropDownList'
  $cbOutputA.DisplayMember = 'Name'
  $form.Controls.Add($cbOutputA)

  $lblOutputB = New-Object System.Windows.Forms.Label
  $lblOutputB.Location = New-Object System.Drawing.Point(12,70)
  $lblOutputB.AutoSize = $true
  $lblOutputB.Text = 'Output B:'
  $form.Controls.Add($lblOutputB)

  $cbOutputB = New-Object System.Windows.Forms.ComboBox
  $cbOutputB.Location = New-Object System.Drawing.Point(80,66)
  $cbOutputB.Size = New-Object System.Drawing.Size(520,21)
  $cbOutputB.DropDownStyle = 'DropDownList'
  $cbOutputB.DisplayMember = 'Name'
  $form.Controls.Add($cbOutputB)

  $lblProfile = New-Object System.Windows.Forms.Label
  $lblProfile.Location = New-Object System.Drawing.Point(12,100)
  $lblProfile.AutoSize = $true
  $lblProfile.Text = 'Profile (name or pattern):'
  $form.Controls.Add($lblProfile)

  $cbProfile = New-Object System.Windows.Forms.ComboBox
  $cbProfile.Location = New-Object System.Drawing.Point(150,96)
  $cbProfile.Size = New-Object System.Drawing.Size(450,21)
  # allow typing a pattern (e.g. Default*)
  $cbProfile.DropDownStyle = 'DropDown'
  $cbProfile.Text = '*'
  $form.Controls.Add($cbProfile)

  $btnRefresh = New-Object System.Windows.Forms.Button
  $btnRefresh.Location = New-Object System.Drawing.Point(80,130)
  $btnRefresh.Size = New-Object System.Drawing.Size(120,25)
  $btnRefresh.Text = 'Refresh Lists'
  $form.Controls.Add($btnRefresh)

  $btnUpdate = New-Object System.Windows.Forms.Button
  $btnUpdate.Location = New-Object System.Drawing.Point(220,130)
  $btnUpdate.Size = New-Object System.Drawing.Size(120,25)
  $btnUpdate.Text = 'Update Profiles'
  $form.Controls.Add($btnUpdate)

  $chkPreview = New-Object System.Windows.Forms.CheckBox
  $chkPreview.Location = New-Object System.Drawing.Point(220,160)
  $chkPreview.Size = New-Object System.Drawing.Size(200,20)
  $chkPreview.Text = 'Preview only (do not write)'
  $form.Controls.Add($chkPreview)

  $lblStatus = New-Object System.Windows.Forms.Label
  $lblStatus.Location = New-Object System.Drawing.Point(360,130)
  $lblStatus.Size = New-Object System.Drawing.Size(240,25)
  $lblStatus.AutoSize = $false
  $lblStatus.TextAlign = 'MiddleLeft'
  $lblStatus.Text = 'Ready'
  $form.Controls.Add($lblStatus)

  function Populate-Lists {
    $lblStatus.Text = 'Refreshing device and profile lists...'
    $cbOutputA.Items.Clear(); $cbOutputB.Items.Clear(); $cbProfile.Items.Clear()

    # Get devices and add (friendlyname|instanceid) to combobox
    try {
      $devs = Get-SoundDevices | Where-Object { $_.Status -eq 'OK' }
      foreach ($d in $devs) {
        $display = $d.FriendlyName
        $cbOutputA.Items.Add([PSCustomObject]@{ Name = $display; ID = $d.InstanceId }) | Out-Null
        $cbOutputB.Items.Add([PSCustomObject]@{ Name = $display; ID = $d.InstanceId }) | Out-Null
      }
      if ($cbOutputA.Items.Count -gt 0) { $cbOutputA.SelectedIndex = 0 }
      if ($cbOutputB.Items.Count -gt 1) { $cbOutputB.SelectedIndex = 1 } elseif ($cbOutputB.Items.Count -gt 0) { $cbOutputB.SelectedIndex = 0 }
    }
    catch { $lblStatus.Text = 'Could not enumerate audio devices'; return }

    # profiles
    try {
      $profiles = Get-Profile | Select-Object -ExpandProperty Name
      foreach ($p in $profiles) { $cbProfile.Items.Add($p) | Out-Null }
      if ($cbProfile.Items.Count -gt 0) { $cbProfile.SelectedIndex = 0 }
    }
    catch { }

    $lblStatus.Text = 'Ready'
  }

  $btnRefresh.Add_Click({ Populate-Lists })

  $btnUpdate.Add_Click({
    # Validate selections
    if ($cbOutputA.SelectedItem -eq $null -or $cbOutputB.SelectedItem -eq $null) {
      $lblStatus.Text = 'Please select two audio outputs.'
      return
    }

    # Get the selected IDs
    $idA = ($cbOutputA.SelectedItem).ID
    $idB = ($cbOutputB.SelectedItem).ID

    if ($idA -eq $idB) {
      $lblStatus.Text = 'Output A and Output B are the same. Choose two different devices.'
      return
    }

    $pattern = $cbProfile.Text
    if ([string]::IsNullOrWhiteSpace($pattern)) { $pattern = '*' }

    $lblStatus.Text = 'Working — updating profiles...'
    try {
      Write-Host "Updating profiles matching pattern: $pattern"
      if ($chkPreview.Checked) {
        $results = Update-SoundboardOutputs -ProfileNamePattern $pattern -OutputIdA $idA -OutputIdB $idB -Preview
        Write-Host "Preview results received."

        # show preview dialog
        $previewForm = New-Object System.Windows.Forms.Form
        $previewForm.Text = 'Preview — Planned Changes'
        $previewForm.Size = New-Object System.Drawing.Size(800,600)
        $previewForm.StartPosition = 'CenterParent'

        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Multiline = $true
        $tb.ScrollBars = 'Vertical'
        $tb.ReadOnly = $true
        $tb.Dock = 'Fill'

        # Build preview text as array then join (avoids StringBuilder issues)
        $previewLines = @()
        if (-not $results -or $results.Count -eq 0) {
          $previewLines += 'No changes detected for the selected profile(s).'
        }
        else {
          foreach ($r in $results) {
            $previewLines += "Manifest: $($r.Manifest)"
            $previewLines += "  Changed actions: $($r.Changes)"
            $previewLines += "  Actions: $([string]::Join(', ', $r.Actions))"
            $previewLines += ''
          }
        }

        Write-Host "Displaying preview with $($results.Count) manifest(s)."

        $tb.Text = ($previewLines -join [System.Environment]::NewLine)
        $previewForm.Controls.Add($tb)
        $previewForm.ShowDialog()
        $lblStatus.Text = 'Preview displayed.'
      }
      else {
        $results = Update-SoundboardOutputs -ProfileNamePattern $pattern -OutputIdA $idA -OutputIdB $idB
        $lblStatus.Text = 'Done — Updated profiles.'
      }
    }
    catch {
      $lblStatus.Text = "Error: $($_.Exception.Message)"
    }
  })

  # initial populate
  Populate-Lists

  [void]$form.ShowDialog()
}

# If the script is executed directly (not dot-sourced), show the GUI
if ($MyInvocation.MyCommand.Path -eq $PSCommandPath) {
  Show-UpdateForm
}

### === End UI ===