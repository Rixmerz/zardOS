<#
  zardOS - plan de energía "zardOS Eficiente": Equilibrado afinado.
  Potencia completa bajo carga (max 100%, turbo eficiente), mínimo consumo en reposo
  (min 5%, aparcamiento de núcleos, PCIe ASPM, USB selective suspend).
  Uso: Set-PowerPlan.ps1            -> plan eficiente
       Set-PowerPlan.ps1 -Max       -> Máximo rendimiento (para jugar/compilar)
#>
param([switch]$Max)
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
if ($Max) {
    $out = powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61   # Ultimate Performance
    $guid = [regex]::Match($out, '[0-9a-f-]{36}').Value
    powercfg -changename $guid 'zardOS Max'
    powercfg -setactive $guid; return
}
$existing = powercfg -list | Select-String 'zardOS Eficiente'
$guid = if ($existing) { [regex]::Match($existing, '[0-9a-f-]{36}').Value } else {
    $g = [regex]::Match((powercfg -duplicatescheme $balanced), '[0-9a-f-]{36}').Value
    powercfg -changename $g 'zardOS Eficiente'; $g }

$P = '54533251-82be-4824-96c1-47b60b740d00'   # processor subgroup
function Set-Both($sub, $set, $ac, $dc) {
    powercfg -attributes $sub $set -ATTRIB_HIDE 2>$null
    powercfg -setacvalueindex $guid $sub $set $ac
    powercfg -setdcvalueindex $guid $sub $set $dc
}
Set-Both $P 893dee8e-2bef-41e0-89c6-b55d0929964c 5 5        # CPU mínimo %
Set-Both $P bc5038f7-23e0-4960-96da-33abaf5935ec 100 100    # CPU máximo %
Set-Both $P be337238-0d82-4146-a960-4f3749d470c7 4 4        # Boost: Efficient Aggressive
Set-Both $P 0cc5b647-c1df-4637-891a-dec35c318583 10 5       # Núcleos mínimos sin aparcar %
Set-Both $P 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 33 50      # EPP: 0=rendimiento 100=ahorro
Set-Both 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 2 2  # PCIe ASPM máximo ahorro
Set-Both 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1 1  # USB selective suspend
Set-Both 0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e 600 300  # Apagar disco (s)
Set-Both 7516b95f-f776-4464-8c53-06167f40cc99 3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e 600 300  # Apagar pantalla (s)
powercfg -setactive $guid
powercfg -h off
