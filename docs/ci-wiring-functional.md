# Functional wiring checks and performance qualification

The default `test_p1wire` run checks allocation layouts, cleanup after failed wiring,
24 allocations from four concurrent callers, and a bounded rendezvous inside all
four prepares of one split buffer. The rendezvous fails if wiring is serialized;
it does not require four physical CPUs or a particular scheduler speedup.

The benchmark still prints its timings in the default run. Run the test binary
with `--bench` on a dedicated performance host to additionally require the existing
1.8x speedup at 16 and 64 MiB for both 1 and 3 microseconds per page. Functional
success does not establish this performance result.

The change addresses a hosted macOS build where the 16 MiB sample reached 1.48x
and failed despite passing the functional allocation checks. It changes only host
test fixtures and their assertions; it does not change the driver wiring policy.

Offline validation on x86 Linux, using ASan/UBSan and host-only substitutions for
ARM barriers, passed both upstream and macOS profiles with CPU affinity restricted
to one CPU (47 checks each). A serialized negative control failed at the bounded
rendezvous as expected. The ARM source still requires validation by macOS CI.

The build workflow also leaves the optional offline recipe export out of the
kernel/kext job: its header archive conflicts with that job's explicit binary-only
output contract. The exporter remains available separately. The cloud build is
for kernel and driver objects; firmware-less objects alone do not qualify a tablet
boot image.

The host simulation now owns and joins its wiring workers at process shutdown.
Previously those threads were detached and continued waiting on a global condition
variable while its destructor ran. The shutdown path is compiled only with
`ADRENO830_HOST_TEST`; the kernel workers and wiring policy are unchanged. Both
portable ASan/UBSan profiles passed with ordinary process teardown, without the
previous host-only successful `_Exit` workaround, and the serial negative control
still failed at the bounded rendezvous. macOS runner validation remains required.

The full diagnostic run 46235599431 identified a separate scheduling assertion in
`test_a830fence`: a single host sleep can cross a 40 ms deadline, so requiring two
completed slices is unreliable. The test now records requested wait intervals
and verifies the 16 ms cap directly. Polling peers complete after observed timeout
slices, rather than an assumed 5 ms scheduling window, with the 1 ms polling cap
also checked directly. Production fence code is unchanged. Targeted macOS run
46237237221 passed both upstream and ADRENO830_MACOS profiles.
