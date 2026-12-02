//! Monterrey Desktop's core: the local library (EPUB, CBZ, CBR), and the local
//! API that lets the web reader (`web/`) run against it as if it were the server.

pub mod api;
pub mod comic;
pub mod epub;
pub mod images;
pub mod model;
pub mod store;
pub mod util;

pub use api::{Core, Request, Response};
pub use store::Store;
