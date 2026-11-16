//! Window-level feedback for actions whose effect is otherwise invisible.
//!
//! Copy/reset/export buttons live in small component functions that only get
//! `&mut App`, not the `Root` entity, so they cannot call `Root::notify_user`
//! directly. This module installs one weak-reference bridge at startup; any
//! component can then emit a toast with just its `App` handle. No strong
//! reference to the root view is kept, so there is no retain cycle.

use std::rc::Rc;

use gpui::{App, Context, Global};

use super::root::Root;

#[derive(Clone)]
pub struct ToastSink {
    send: Rc<dyn Fn(&str, bool, &mut App)>,
}

impl Global for ToastSink {}

/// Called once from `Root::new`.
pub fn install(cx: &mut Context<Root>) {
    let weak = cx.entity().downgrade();
    cx.set_global(ToastSink {
        send: Rc::new(move |text: &str, error: bool, app: &mut App| {
            let weak = weak.clone();
            let text = text.to_string();
            // Copy callbacks can already be updating Root; release that borrow first.
            app.defer(move |app| {
                let _ = weak.update(app, |this, cx| this.notify_user(text, error, cx));
            });
        }),
    });
}

/// Short success feedback. `error` is kept for callers that copied nothing.
pub fn toast(cx: &mut App, text: &str) {
    let sink = cx.try_global::<ToastSink>().cloned();
    if let Some(sink) = sink {
        (sink.send)(text, false, cx);
    }
}
