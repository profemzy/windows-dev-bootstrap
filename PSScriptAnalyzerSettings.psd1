@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Colour and the live log are the point of a console installer; results travel as objects and events.
        'PSAvoidUsingWriteHost'
        # Component scripts dot-source the library into their own scope, so shared run state has to be global.
        'PSAvoidGlobalVars'
        # State changes are gated by Context.DryRun, which also reaches native programs. -WhatIf would not.
        'PSUseShouldProcessForStateChangingFunctions'
        # Test-CommandExists reads better than any singular form, and is a public name.
        'PSUseSingularNouns'
        # Install-All.ps1 -Profile is public. It shadows $PROFILE only inside that script.
        'PSAvoidAssignmentToAutomaticVariable'
        # Reports false positives for variables used in script blocks, which every component script relies on.
        'PSUseDeclaredVarsMoreThanAssignments'
        'PSReviewUnusedParameter'
    )
    Rules        = @{
        PSUseCompatibleSyntax = @{ Enable = $true; TargetVersions = @('5.1', '7.0') }
    }
}
