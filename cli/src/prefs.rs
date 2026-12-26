//! The settings Radian's Tweaks page also uses. Radian sees changes straight away.
use std::env;

use anyhow::{Result, bail};
use core_foundation::{
    base::TCFType,
    boolean::CFBoolean,
    propertylist::CFPropertyListRef,
    string::{CFString, CFStringRef},
};

unsafe extern "C" {
    fn CFPreferencesGetAppBooleanValue(key: CFStringRef, app: CFStringRef, valid: *mut u8) -> u8;
    fn CFPreferencesSetAppValue(key: CFStringRef, value: CFPropertyListRef, app: CFStringRef);
    fn CFPreferencesAppSynchronize(app: CFStringRef) -> u8;
}

fn domain() -> CFString {
    CFString::new(&env::var("RADIANTWEAKS_DOMAIN").ok().filter(|name| !name.is_empty()).unwrap_or("com.radiantweaks".into()))
}

/// Nothing if it was never set.
pub fn get(key: &str) -> Option<bool> {
    let mut valid = 0;
    let on = unsafe { CFPreferencesGetAppBooleanValue(CFString::new(key).as_concrete_TypeRef(), domain().as_concrete_TypeRef(), &mut valid) != 0 };
    (valid != 0).then_some(on)
}

pub fn set(key: &str, on: bool) -> Result<()> {
    let domain = domain();
    let saved = unsafe {
        CFPreferencesSetAppValue(CFString::new(key).as_concrete_TypeRef(), CFBoolean::from(on).as_CFTypeRef(), domain.as_concrete_TypeRef());
        CFPreferencesAppSynchronize(domain.as_concrete_TypeRef())
    };
    if saved == 0 { bail!("Couldn't save your tweaks.") }
    Ok(())
}
