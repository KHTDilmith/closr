//! Verification for Opt-6 release profile:
//! 1. Tokio task panic isolation under release profile (unwind preserves process stability).
//! 2. std::panic::catch_unwind safely catches panic without aborting.
//! 3. Sibling tasks on Tokio runtime continue normal execution during/after a task panic.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

#[tokio::test]
async fn test_release_tokio_task_panic_isolation() {
    let sibling_survived = Arc::new(AtomicBool::new(false));
    let sibling_flag = sibling_survived.clone();

    // Spawn a sibling task that sleeps and then asserts success
    let sibling_handle = tokio::spawn(async move {
        tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;
        sibling_flag.store(true, Ordering::SeqCst);
        "sibling_ok"
    });

    // Spawn a task that intentionally panics
    let panicking_handle = tokio::spawn(async {
        panic!("Intentional panic to verify Tokio task isolation in release profile");
    });

    // The panicking task should return an Err(JoinError) with is_panic() == true
    let panic_res = panicking_handle.await;
    assert!(panic_res.is_err(), "Panicking task must return JoinError");
    assert!(
        panic_res.unwrap_err().is_panic(),
        "JoinError must indicate task panicked (unwind intact)"
    );

    // The sibling task must have survived and completed successfully
    let sibling_res = sibling_handle.await;
    assert_eq!(
        sibling_res.expect("sibling must succeed"),
        "sibling_ok",
        "Sibling task must not be disrupted by panicked task"
    );
    assert!(sibling_survived.load(Ordering::SeqCst));
}

#[test]
fn test_release_catch_unwind_intact() {
    let caught = catch_unwind(AssertUnwindSafe(|| {
        panic!("Controlled panic inside catch_unwind");
    }));
    assert!(
        caught.is_err(),
        "std::panic::catch_unwind must capture the panic cleanly under release profile"
    );
}
