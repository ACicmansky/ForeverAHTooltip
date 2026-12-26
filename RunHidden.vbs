' Runs Update-Prices.cmd --silent in a hidden window (0) without waiting (False). The scheduled task
' created by Update-Prices.cmd calls this, so periodic refreshes never flash a console while gaming.
Dim fso, script
Set fso = CreateObject("Scripting.FileSystemObject")
script = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "Update-Prices.cmd")
CreateObject("WScript.Shell").Run """" & script & """ --silent", 0, False
