@{
    Severity = @('Error', 'Warning')
    Rules    = @{
        PSUseCompatibleSyntax      = @{
            Enable         = $true
            TargetVersions = @('7.6')
        }
        PSUseConsistentIndentation = @{
            Enable          = $true
            Kind            = 'space'
            IndentationSize = 4
        }
        PSUseConsistentWhitespace  = @{
            Enable                                  = $true
            CheckOperator                           = $true
            CheckSeparator                          = $true
            CheckOpenBrace                          = $true
            CheckOpenParen                          = $true
            IgnoreAssignmentOperatorInsideHashTable = $true
        }
        PSAvoidTrailingWhitespace  = @{
            Enable = $true
        }
    }
}
