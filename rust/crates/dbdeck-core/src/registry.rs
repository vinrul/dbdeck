use std::collections::HashMap;
use std::sync::Arc;

use crate::error::{DbError, DbResult};
use crate::model::{DriverCapabilities, EngineKind};
use crate::traits::DatabaseDriver;

/// Dynamic registry of modular database drivers.
#[derive(Default)]
pub struct DriverRegistry {
    drivers: HashMap<EngineKind, Arc<dyn DatabaseDriver>>,
}

impl DriverRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register<D: DatabaseDriver + 'static>(&mut self, driver: D) {
        let kind = driver.kind();
        self.drivers.insert(kind, Arc::new(driver));
    }

    pub fn register_arc(&mut self, driver: Arc<dyn DatabaseDriver>) {
        self.drivers.insert(driver.kind(), driver);
    }

    pub fn get(&self, kind: EngineKind) -> DbResult<Arc<dyn DatabaseDriver>> {
        self.drivers.get(&kind).cloned().ok_or_else(|| {
            DbError::UnsupportedCapability(format!(
                "No driver registered for engine {}",
                kind.display_name()
            ))
        })
    }

    pub fn supported_engines(&self) -> Vec<(EngineKind, DriverCapabilities)> {
        let mut items: Vec<_> = self
            .drivers
            .iter()
            .map(|(k, d)| (*k, d.capabilities()))
            .collect();
        items.sort_by_key(|(k, _)| k.display_name());
        items
    }
}
