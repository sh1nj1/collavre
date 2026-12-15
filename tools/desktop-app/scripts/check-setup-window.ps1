# Use Windows PowerShell for the .NET Framework UI Automation assemblies.
param(
    [Parameter(Mandatory)][int]$AppId,
    [Parameter(Mandatory)][string]$Heading
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$name = [System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::NameProperty, $Heading)
$id = [System.Windows.Automation.PropertyCondition]::new(
    [System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'desktop-setup-title')
$condition = [System.Windows.Automation.OrCondition]::new($name, $id)
$deadline = (Get-Date).AddSeconds(45)
do {
    Start-Sleep -Milliseconds 500
    $handle = (Get-Process -Id $AppId).MainWindowHandle
    if ($handle -eq [IntPtr]::Zero) { continue }
    try {
        $window = [System.Windows.Automation.AutomationElement]::FromHandle($handle)
        $element = $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
        if ($element -and !$element.Current.IsOffscreen) { exit 0 }
    } catch [System.Windows.Automation.ElementNotAvailableException] {
        # WebView2 can replace the splash document during the UI tree walk.
    }
} while ((Get-Date) -lt $deadline)
throw 'Setup heading was not visible in the desktop window'
