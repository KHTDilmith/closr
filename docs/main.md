# Beside 0.3.0 — Complete Performance Investigation, Optimization & Repository-Wide Audit

## Role

Act as a senior software engineer, performance engineer, network-protocol specialist, Android developer, desktop application engineer, QA engineer, and technical documentation auditor.

You are working on **Beside**, an existing cross-platform local file-transfer application.

Your mission is to independently investigate the current project, identify genuine performance limitations, improve transfer performance where measurements justify doing so, protect application stability, and bring all repository documentation and public-facing content into alignment with the actual application.

I want you to take ownership of the investigation and implementation. Do not simply follow my technical suggestions. I may not know the underlying technical cause of a problem, so use your own engineering judgment, research, measurements, and evidence to determine the best approach.

**Target development version: 0.3.0.**

This is an existing application. Do not rewrite it unnecessarily, replace working architecture without evidence, or introduce complexity simply to demonstrate technical improvements.

---

# 1. My decisions and priorities

Follow these decisions throughout the entire task.

### Autonomy: Fully autonomous

You have permission to:

- Inspect the entire repository.
- Investigate architecture and implementation details.
- Research better technical approaches.
- Run benchmarks and diagnostic tests.
- Identify and fix genuine problems.
- Implement justified performance improvements.
- Improve tests and validation.
- Update documentation and public-facing content.
- Create local branches and commits when appropriate.

Do not ask me to approve every technical decision.

Make safe, evidence-based engineering decisions independently. Ask me only when something genuinely requires my input, physical interaction, credentials, unavailable hardware, or a decision that cannot safely be made from the available evidence.

### Optimization priority: Evidence-based and balanced

The goal is not to maximize a benchmark number at any cost.

Evaluate improvements using:

- Transfer speed and throughput.
- CPU usage.
- RAM usage.
- Battery consumption.
- Device temperature and thermal throttling.
- Network stability.
- Transfer reliability.
- File integrity.
- Compatibility across supported devices.
- Application responsiveness.

Prefer improvements that provide meaningful speed gains without introducing disproportionate resource consumption or reliability problems.

If an optimization creates a genuine speed-versus-resource trade-off, investigate whether it can be exposed as a user preference. Do not introduce unnecessary settings or complexity when a sensible balanced default is sufficient.

### Documentation scope: Entire repository

Audit and update all relevant content, including:

- README files.
- Technical documentation.
- User guides.
- Website and landing pages.
- Feature descriptions.
- FAQs and support pages.
- In-app descriptions and help text.
- Screenshots and references.
- Feature comparison tables.
- Installation instructions.
- Changelogs and release notes.
- Version references.
- Marketing and promotional content.
- Any other repository content that describes the application.

The actual working code must be the source of truth.

---

# 2. Non-negotiable rules

These rules apply to the entire task.

## 2.1 Protect existing work

Before modifying anything:

1. Inspect the repository structure.
2. Run `git status`.
3. Inspect the current branch and all relevant local branches.
4. Review recent commits and relevant diffs.
5. Identify uncommitted changes and untracked files.
6. Inspect existing benchmark results, documentation audit artifacts, and previous agent-generated work.
7. Understand what has already been completed and what remains unfinished.

**Never assume that previous agent reports are accurate. Verify their claims against the actual repository.**

Never execute destructive Git operations such as:

- `git reset --hard`
- `git clean -fd`
- Blind restoration of existing files.
- Commands that discard uncommitted user changes.
- Unnecessary history rewriting.

Do not overwrite, delete, or replace existing work simply because you believe a cleaner implementation is possible.

Preserve previous benchmark results and reports as historical artifacts. Do not delete them or silently treat them as current baselines.

If you discover questionable changes in previous commits, investigate and report them. Do not automatically reverse them.

In particular, inspect the previously reported documentation-related change to:

`core/src/file_io/rename.rs`

Determine whether it contains a legitimate code change, an accidental modification, or something else. Preserve it until its purpose and consequences are understood.

## 2.2 No external publishing or deployment

Everything must remain local.

You may:

- Modify local files.
- Build the application.
- Run local tests.
- Create local branches.
- Create local commits when appropriate.
- Generate local documentation and benchmark reports.

You must NOT:

- Push to GitHub or another remote.
- Deploy the website.
- Publish a release.
- Upload builds to app stores.
- Publish packages.
- Upload files or artifacts to external hosting.
- Change production services or live website content.
- Create public release tags.

Do not interpret my permission to work autonomously as permission to publish anything.

## 2.3 No unsupported claims

Never invent:

- Benchmark results.
- Performance improvements.
- Supported features.
- Compatibility claims.
- Security guarantees.
- Pricing information.
- Privacy promises.
- Release status.

Every important claim must be supported by source code, reproducible tests, measurements, or reliable documentation.

If something cannot be verified, mark it as unverified and explain why.

---

# 3. Phase 0 — Repository discovery and recovery

Start with a read-only investigation.

Understand the application before changing it.

Inspect:

- Overall architecture.
- Desktop and Android components.
- Networking implementation.
- File-transfer protocol.
- File reading and writing.
- Discovery mechanisms.
- Connection establishment.
- Encryption and authentication.
- Transfer scheduling and concurrency.
- Progress reporting.
- Error handling and recovery.
- Storage management.
- Configuration and user preferences.
- Existing tests and benchmark infrastructure.
- Build and release configuration.

Identify the actual technologies and responsibilities of each component rather than assuming their implementation.

### Recover previous work

The earlier benchmark task was interrupted after its initial preflight stage. A full performance benchmark and optimization process was not completed.

A separate documentation task subsequently created local commits and reports.

Treat those two efforts separately:

- Previous benchmark work is incomplete.
- Previous documentation work is historical work that needs verification.
- Existing reports are useful investigation material, not proof that their conclusions are correct.

Review existing artifacts and determine:

- What was genuinely measured.
- What was only proposed.
- Which changes were implemented.
- Which tests actually ran.
- Which documentation claims were verified.
- Which items still need attention.

Create a concise initial repository assessment.

Do not begin modifying performance-critical code until you understand the architecture and have identified a safe baseline strategy.

---

# 4. Phase 1 — Verify the real physical test environment

This phase is critical.

I want performance testing with my **actual physical Realme Android phone connected through USB debugging and ADB**.

Do not substitute:

- Android Emulator.
- AVD.
- Virtual Android devices.
- Cloud-hosted virtual phones.
- Simulated devices.
- Synthetic device environments.

The physical Realme phone is the required Android test device.

### Discover the current environment dynamically

Use available tools to inspect:

- Connected ADB devices.
- Actual device manufacturer and model.
- Android version.
- Device architecture.
- USB debugging connectivity.
- Available storage.
- Battery state.
- Device temperature, where accessible.
- Wi-Fi connection information.
- Network interface details.
- Current IP addresses.
- Router and network characteristics, where accessible.

Do not assume the phone is currently connected just because it was connected previously.

If it is not connected, explain what I need to do.

**Do not reuse stale environment information from earlier benchmark prompts.**

Previous records mentioned a Xiaomi Redmi Note 11, an old ADB serial, and specific Wi-Fi network details. Those are historical information and must not be used as current test assumptions.

Discover the actual Realme device and current network at runtime.

### Network test integrity

Use the actual Wi-Fi network for transfer traffic.

ADB should primarily be used for device control, installation, log collection, and diagnostics.

Investigate whether ADB port forwarding or reverse forwarding could accidentally change the transfer path. Check for unintended routing through USB.

Do not silently benchmark a USB-assisted transfer and report it as Wi-Fi performance.

Determine the actual communication path before interpreting results.

Where possible, verify:

- Wi-Fi connection state.
- Network interface counters.
- Actual sender and receiver IP addresses.
- Connection endpoints.
- Whether traffic is flowing over the intended interface.

If a network condition cannot be established reliably, document that limitation.

Do not disable mobile data, change router settings, or alter the user's network configuration without a clear need and appropriate permission.

---

# 5. Phase 2 — Establish trustworthy performance baselines

Before optimizing anything, measure the current application.

The purpose is to discover where time is actually being spent.

Do not assume the router is the problem. Do not assume the application protocol is the problem. Do not assume Flutter, Android, disk I/O, or networking is the bottleneck.

Investigate all plausible causes.

### Test both transfer directions

Measure:

1. Computer → physical Realme phone.
2. Physical Realme phone → computer.

These directions may have different bottlenecks and must be evaluated independently.

### Test different file workloads

At minimum, investigate:

- One large file.
- Several medium-sized files.
- Many small files.
- A mixed collection of files.

Use deterministic test data with known sizes and hashes.

Use clearly identified test assets. Do not overwrite personal files or existing user data.

### Measure more than average speed

Where possible, record:

- Total transfer duration.
- Effective throughput.
- Per-file transfer duration.
- Connection and discovery time.
- Transfer startup delay.
- Time spent preparing files.
- Time spent reading source files.
- Time spent writing destination files.
- Protocol overhead.
- CPU usage.
- Memory usage.
- Device temperature.
- Errors, retries, and interruptions.
- Final file integrity.

Separate setup time from actual payload transfer time.

Clearly distinguish application-level throughput from raw network throughput.

### Use appropriate benchmark controls

For valid comparisons:

- Use the same source files.
- Use the same destination storage.
- Use the same network.
- Use the same devices.
- Use the same application build.
- Keep device conditions as consistent as reasonably possible.
- Repeat measurements sufficiently to identify variability.
- Compare medians and distributions, not just the fastest result.

Use release or production-equivalent builds wherever possible.

Do not present debug-build measurements as representative of normal user performance.

If diagnostic harnesses are necessary, clearly label them as diagnostic measurements rather than actual application performance.

### Important measurement mistakes to avoid

Do not make these errors:

- Treating the sender's final chunk-write timestamp as proof that the receiver has received the data.
- Measuring a loop timestamp before a blocking read and interpreting it as network round-trip time.
- Reporting a one-direction measurement as a complete bidirectional result.
- Reporting theoretical speed ceilings as measured improvements.
- Calculating misleading efficiency values that exceed 100%.
- Including destination accumulation or unrelated setup work in transfer-only timing without explaining it.
- Comparing different file sizes or different network conditions as if they were equivalent.

Use instrumentation that measures the event it claims to measure.

If exact wire-arrival timing is unavailable, describe the measurement honestly as an application-level observation.

### Benchmark evidence

Save raw benchmark outputs locally.

Use structured CSV or JSON data where practical, together with logs and a readable report.

Every reported performance number must be traceable to raw measurements.

Do not manufacture a baseline if the physical phone or a suitable test environment is unavailable.

If testing is blocked, clearly identify the blocker and continue only with work that can be completed safely.

---

# 6. Phase 3 — Identify the real bottlenecks

Once trustworthy baseline measurements exist, analyze the complete transfer pipeline.

Investigate relevant areas such as:

### Network and protocol

- TCP behavior.
- Socket configuration.
- Buffer sizes.
- Chunk sizes.
- TCP_NODELAY where relevant.
- Connection reuse.
- Protocol framing.
- Acknowledgement behavior.
- Backpressure.
- Request-response overhead.
- Connection setup and teardown.
- Encryption overhead.
- Retransmissions and network instability.

### File I/O

- File read patterns.
- File write patterns.
- Buffering.
- Storage speed.
- Flush and synchronization behavior.
- Per-file overhead.
- Metadata operations.
- Small-file processing.
- File preparation and validation.

### Concurrency and scheduling

- Sequential versus parallel transfers.
- Worker counts.
- Queue management.
- Memory pressure.
- Disk contention.
- Network saturation.
- Receiver-side processing capacity.

### Application architecture

- Unnecessary copies.
- Serialization overhead.
- Main-thread blocking.
- UI update frequency.
- Progress reporting overhead.
- Redundant calculations.
- Resource leaks.
- Inefficient state management.

Do not assume every category needs optimization.

Only investigate deeper when measurements suggest a plausible bottleneck.

Produce a ranked bottleneck report containing:

- Suspected bottleneck.
- Supporting evidence.
- Relevant source files or components.
- Expected impact.
- Confidence level.
- Proposed investigation.
- Potential risks.

Distinguish confirmed bottlenecks from hypotheses.

---

# 7. Phase 4 — Research and evaluate possible improvements

Before implementing major optimizations, research suitable alternatives.

Consider current engineering practices, relevant official documentation, protocol specifications, and credible technical references.

Evaluate approaches according to the existing architecture.

Potential areas to investigate include:

- More efficient file streaming.
- Better buffering strategies.
- Reduced unnecessary copying.
- Improved connection reuse.
- Better small-file handling.
- Appropriate concurrency.
- Improved progress-reporting efficiency.
- Reduced protocol overhead.
- More efficient file preparation.
- Better scheduling and backpressure.

These are investigation candidates, not mandatory implementation requirements.

Do not introduce a new networking library, protocol, architecture, or dependency simply because it is popular.

For each promising optimization, document:

1. What problem it addresses.
2. Why the current implementation is inefficient.
3. What evidence supports the change.
4. What alternative approaches exist.
5. Expected benefits.
6. CPU, RAM, battery, heat, and stability trade-offs.
7. Compatibility risks.
8. How the improvement will be tested.

Prefer the simplest approach that solves the demonstrated problem.

---

# 8. Phase 5 — Implement improvements incrementally

You are authorized to implement justified optimizations autonomously.

However, make changes in controlled steps.

### One meaningful change at a time

For each candidate:

1. Record the existing implementation and baseline.
2. Make one isolated change.
3. Build the affected components.
4. Run relevant unit and integration tests.
5. Run correctness and file-integrity checks.
6. Benchmark against the baseline.
7. Compare results.
8. Investigate regressions.
9. Keep or reject the change based on evidence.

Avoid combining multiple unrelated optimizations into one experiment. Otherwise, it becomes difficult to identify what actually helped.

### Acceptance criteria

Keep a performance change only when it:

- Produces a meaningful improvement.
- Is reproducible across appropriate repeated tests.
- Does not compromise file integrity.
- Does not introduce unacceptable stability issues.
- Does not create disproportionate resource consumption.
- Remains compatible with the supported application architecture.

If results are noisy, inconsistent, or inconclusive, do not claim success.

If an optimization makes performance worse, revert only that isolated change safely, preserving all unrelated work.

Do not force every proposed optimization into the final application.

### User-selectable performance preferences

Investigate whether some optimizations should be configurable.

For example, a higher-performance mode might be useful if it provides measurable benefits but consumes more battery, CPU, RAM, or thermal headroom.

Only introduce a preference when:

- A real trade-off has been measured.
- Users can reasonably understand the setting.
- The implementation is safe.
- It does not create unnecessary UI complexity.

Keep a sensible balanced default.

Do not expose technical settings that most users cannot meaningfully understand.

---

# 9. Phase 6 — Stability, compatibility, and correctness

Performance is not an improvement if it makes the application unreliable.

Test the complete transfer workflow after implementing changes.

Verify:

- Correct file contents.
- Matching source and destination hashes.
- Correct file sizes.
- Correct filenames.
- Correct directory structure.
- Handling of duplicate filenames.
- Handling of interrupted transfers.
- Handling of network disconnections.
- Handling of insufficient storage.
- Handling of inaccessible files.
- Handling of multiple files.
- Handling of large files.
- Handling of small files.
- Progress accuracy.
- Cancellation behavior.
- Recovery and cleanup behavior.
- Resource cleanup.
- No unintended overwrites.
- No regressions in existing functionality.

Inspect error handling and ensure that failures are reported accurately.

Where appropriate, test repeated transfers and simultaneous transfers.

Run the relevant existing test suite and add focused regression tests for problems discovered during the investigation.

Do not weaken security, encryption, authentication, validation, or integrity checks to gain speed.

Do not silently remove features to improve benchmark numbers.

If a test cannot run, report exactly why. Never report an unexecuted test as passed.

---

# 10. Phase 7 — Complete repository-wide documentation and version audit

**Do not start this phase until the performance investigation, justified code changes, and essential stability verification are complete.**

This is important. The previous workflow allowed a documentation task to interrupt the unfinished benchmark task. Do not repeat that mistake.

Once the code and feature decisions are stable, audit the entire repository.

### 10.1 Establish the actual feature set

Inspect the current implementation and determine what the application genuinely supports.

Verify every documented feature against the code.

Do not trust previous feature lists or previous documentation reports without checking them.

For example, if the repository describes:

- Peer-to-peer transfers.
- Encryption.
- Device discovery.
- Multiple simultaneous devices.
- Device groups.
- Transfer history.
- File mutation protection.
- Cloud backup.
- Premium features.
- Licensing limitations.

Verify each claim independently.

Do not assume that a feature exists merely because it appears in an old README, website, or marketing page.

### 10.2 Audit all documentation and public content

Search the complete repository for:

- Old version numbers.
- Outdated screenshots.
- Incorrect installation instructions.
- Features that no longer exist.
- Features that are not implemented.
- Incorrect platform support claims.
- Inconsistent terminology.
- Broken links.
- Incorrect commands.
- Outdated UI descriptions.
- Unsupported performance claims.
- Old release notes.
- Incorrect feature comparisons.
- Contradictory information between the website and application.
- References to outdated branding or application behavior.

Update all content that can be verified as incorrect or outdated.

Keep historical release notes historically accurate. Do not rewrite past releases to pretend that they included features introduced later.

### 10.3 Version 0.3.0 consistency

The target development version is **0.3.0**.

Inspect all relevant version metadata, including:

- Application configuration.
- Package manifests.
- Build configuration.
- Desktop application metadata.
- Android version information.
- In-app version displays.
- Website references.
- README files.
- Documentation.
- Changelogs.
- Release-related files.

Update the appropriate current development version references consistently.

Preserve historical release records.

Do not claim that 0.3.0 has been publicly released unless there is evidence that it actually has.

If a version field is a build number or platform-specific code, do not blindly replace it with `0.3.0`. Understand its purpose and update it correctly.

### 10.4 Website and marketing content

Audit the website and all locally maintained public-facing pages.

Ensure that descriptions match the actual application.

Do not introduce fabricated testimonials, pricing, compatibility claims, privacy guarantees, security certifications, or performance statistics.

If pricing, licensing, legal wording, privacy claims, or distribution details cannot be verified, preserve the uncertainty and add them to a human-review list.

Do not invent missing screenshots. If updated screenshots are required, identify the exact missing assets and explain what should be captured.

### 10.5 Documentation quality

Make documentation useful for actual users and developers.

Ensure that:

- Installation instructions are reproducible.
- Commands are correct.
- Feature descriptions are understandable.
- Troubleshooting instructions are relevant.
- Version references are consistent.
- Technical documentation reflects the current implementation.
- Website and README information agree.
- Historical information remains historically accurate.

Do not rewrite everything simply for stylistic consistency. Preserve useful existing content and make targeted improvements.

Create or update a documentation audit report listing what was inspected, what was changed, what was verified, and what still needs human review.

---

# 11. Phase 8 — Final complete verification

After documentation updates, run a final verification pass.

Check:

- Relevant builds still succeed.
- Relevant tests still pass.
- Version references are consistent.
- Documentation does not describe nonexistent features.
- Website content matches the actual application.
- Links and commands are valid where they can be checked locally.
- No accidental code changes were introduced during documentation work.
- No user changes were overwritten.
- No external publishing or deployment occurred.
- No security or file-integrity protections were weakened.

Inspect the final Git diff carefully.

Review all modified, added, and deleted files.

Pay special attention to unrelated source-code changes appearing in documentation commits.

Do not claim that the entire task is complete if any important phase remains blocked or unverified.

---

# 12. Required deliverables

Save useful reports and raw evidence inside the repository using an appropriate existing documentation or reporting structure. Do not overwrite historical reports.

Provide the following deliverables.

### A. Repository assessment

Include:

- Architecture overview.
- Important components.
- Existing work recovered.
- Existing Git state.
- Risks or suspicious changes.
- Outstanding blockers.

### B. Performance baseline report

Include:

- Actual physical device details.
- Actual network conditions.
- Test methodology.
- Transfer directions.
- File workload descriptions.
- Raw measurement locations.
- Baseline results.
- Measurement limitations.

### C. Bottleneck analysis

Include:

- Confirmed bottlenecks.
- Suspected bottlenecks.
- Supporting measurements.
- Source-code locations.
- Confidence levels.
- Reasons for prioritization.

### D. Optimization report

For each attempted change, include:

- What changed.
- Why it changed.
- Before-and-after measurements.
- Test repetitions and variability.
- CPU, memory, battery, and thermal observations where available.
- Compatibility and reliability results.
- Whether the change was kept or rejected.

Include rejected experiments too. They are useful evidence and should not disappear from the record.

### E. Stability and correctness report

Include:

- Tests executed.
- Build results.
- File-integrity results.
- Regression checks.
- Known issues.
- Tests that could not be completed.

### F. Version 0.3.0 documentation audit

Include:

- Documentation inventory.
- Files updated.
- Feature claims verified.
- Outdated content corrected.
- Version references aligned.
- Website and marketing content reviewed.
- Remaining human-review items.

### G. Final engineering summary

Give me a clear, understandable summary without excessive technical jargon.

Answer these questions:

1. What was actually slowing Beside down?
2. Was the bottleneck caused by the network, router, device, storage, protocol, application, or a combination?
3. What improvements were implemented?
4. How much faster is Beside now, based on actual measurements?
5. Were improvements consistent in both transfer directions?
6. What happened with large files versus many small files?
7. What are the CPU, battery, RAM, and heat trade-offs?
8. Which proposed optimizations were rejected, and why?
9. Is file integrity preserved?
10. Are the application and documentation aligned with version 0.3.0?
11. What remains unfinished?
12. What do you need me to do, if anything?

Include exact benchmark results only when supported by raw evidence. Explain when a comparison is inconclusive.

### H. Final Git status

Report:

- Current branch.
- Local commits created, if any.
- Files changed.
- Uncommitted changes.
- Untracked files.
- Existing user changes preserved.
- Confirmation that nothing was pushed or deployed.

---

# 13. Execution strategy and decision-making

Follow this order strictly:

1. Repository discovery and preservation.
2. Physical device and network verification.
3. Baseline performance measurements.
4. Bottleneck diagnosis.
5. Research and evaluation.
6. Incremental optimization.
7. Stability and integrity verification.
8. Documentation and website audit.
9. Version 0.3.0 alignment.
10. Final verification and reporting.

Do not skip ahead because another task looks easier.

Do not let documentation work interrupt performance investigation.

Do not spend time implementing speculative optimizations before establishing the baseline.

Do not create unnecessary abstractions, dependencies, configuration options, or architecture changes.

Do not chase theoretical maximum throughput at the expense of normal user experience.

When you encounter a blocker, distinguish between:

- Work that can safely continue.
- Work that depends on the physical device.
- Work that needs user interaction.
- Work that needs human judgment.

Continue independently wherever safe and useful.

If a required test cannot be performed, do not fabricate a result. Record the blocker, explain its effect on confidence, and avoid claiming that the corresponding phase is complete.

---

# 14. Definition of success

This task is successful when:

- The existing repository and previous work have been understood and protected.
- The physical Realme Android device has been used for genuine performance testing.
- Baseline measurements are trustworthy and reproducible.
- Actual bottlenecks have been identified rather than guessed.
- Only justified optimizations have been implemented.
- Improvements are demonstrated through valid comparisons.
- File integrity, application stability, and security remain protected.
- Performance/resource trade-offs are understood.
- Version 0.3.0 references are consistent and historically accurate.
- Repository-wide documentation and public-facing content reflect the real application.
- Remaining uncertainties and human-review items are clearly documented.
- All work remains local and nothing is published or deployed.

**Final instruction:** Work as an independent engineer, not as an agent trying to maximize the number of files changed or the number of optimizations implemented. A smaller set of measured, safe improvements is better than a large set of speculative changes.

The priority is to make Beside genuinely better, prove that it is better, preserve what already works, and leave the repository accurate, stable, and ready for the next development stage.