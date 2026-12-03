// SPDX-License-Identifier: AGPL-3.0-only
use super::*;
use std::{
    panic::{catch_unwind, AssertUnwindSafe},
    ptr, slice,
};

fn std(tv: u32) -> Option<Standard> {
    match tv {
        0 => Some(Standard::Pal),
        1 => Some(Standard::Ntsc),
        _ => None,
    }
}
fn status(r: impl FnOnce() -> Result<(), Error>) -> i32 {
    match catch_unwind(AssertUnwindSafe(r)) {
        Ok(Ok(())) => 0,
        Ok(Err(Error::InvalidFrame)) => -1,
        Ok(Err(Error::InvalidSignal)) => -2,
        Ok(Err(Error::InvalidSettings)) => -3,
        Ok(Err(Error::SyncLost)) => -4,
        Ok(Err(Error::ThreadPool)) => -5,
        Ok(Err(Error::OutOfOrderFrame)) => -6,
        Ok(Err(Error::InjectedFault)) => -7,
        Err(_) => -127,
    }
}

#[no_mangle]
pub extern "C" fn aa_cvbs_engine_new(workers: u32) -> *mut Engine {
    catch_unwind(|| {
        Engine::new(workers as usize).map_or(ptr::null_mut(), |e| Box::into_raw(Box::new(e)))
    })
    .unwrap_or(ptr::null_mut())
}
#[no_mangle]
pub unsafe extern "C" fn aa_cvbs_engine_free(engine: *mut Engine) {
    if !engine.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| drop(Box::from_raw(engine))));
    }
}
#[no_mangle]
pub extern "C" fn aa_cvbs_sample_count(tv: u32, frame: u64) -> usize {
    std(tv).and_then(|s| s.sample_count(frame)).unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn aa_cvbs_encode(
    engine: *const Engine,
    tv: u32,
    frame: u64,
    rgb: *const f32,
    rgb_len: usize,
    out: *mut f32,
    out_len: usize,
) -> i32 {
    status(|| {
        let e = engine.as_ref().ok_or(Error::InvalidSettings)?;
        let s = std(tv).ok_or(Error::InvalidSettings)?;
        let needed = s.sample_count(frame).ok_or(Error::InvalidSignal)?;
        if rgb.is_null() || rgb_len != s.height() * WIDTH * 3 {
            return Err(Error::InvalidFrame);
        }
        if out.is_null() || out_len < needed {
            return Err(Error::InvalidSignal);
        }
        let rgb = slice::from_raw_parts(rgb.cast::<Pixel>(), rgb_len / 3);
        let v = e.encode(s, frame, rgb, EncoderDamage::default())?;
        ptr::copy_nonoverlapping(v.as_ptr(), out, v.len());
        Ok(())
    })
}

#[no_mangle]
pub unsafe extern "C" fn aa_cvbs_decode(
    engine: *const Engine,
    tv: u32,
    frame: u64,
    signal: *const f32,
    signal_len: usize,
    out: *mut f32,
    out_len: usize,
) -> i32 {
    status(|| {
        let e = engine.as_ref().ok_or(Error::InvalidSettings)?;
        let s = std(tv).ok_or(Error::InvalidSettings)?;
        if signal.is_null() || s.sample_count(frame) != Some(signal_len) {
            return Err(Error::InvalidSignal);
        }
        if out.is_null() || out_len < s.height() * WIDTH * 3 {
            return Err(Error::InvalidFrame);
        }
        let input = slice::from_raw_parts(signal, signal_len);
        let pixels = e
            .decode(s, frame, input, DecoderSettings::default(), None)?
            .rgb;
        ptr::copy_nonoverlapping(pixels.as_ptr().cast::<f32>(), out, pixels.len() * 3);
        Ok(())
    })
}
