# Risk thresholds for Measure-RebootRisk / Invoke-RebootAudit -ConfigPath.
# Only these two keys are allowed; values are whole days from 1 to 3650.
# Parameters given on the command line win over this file.
@{
    # Flag a reboot that has been pending for more than this many days (default 7).
    PendingRebootDays = 7

    # Flag a host with no real (cold) restart for more than this many days (default 14).
    NoRealRestartDays = 21
}
