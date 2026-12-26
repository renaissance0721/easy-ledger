#Requires -Version 7.2
# Compatibility for the original Android-only commands.
. "$PSScriptRoot/signing-backup.ps1"
function Export-AndroidIdentity($Directory, $Path, $Password, $Confirm) {
    return (Export-SigningBackup $Directory $Path $Password $Confirm Android).Android
}
function Import-AndroidIdentity($Directory, $Path, $Password, $ExpectedHash) {
    Import-SigningBackup $Directory $Path $Password Android @{ Android = $ExpectedHash }
    return $ExpectedHash
}
