use rustfft::{num_complex::Complex32, Fft, FftPlanner};
use std::cell::RefCell;
use std::sync::Arc;

pub struct RadioDSPFFT {
    plan: Arc<dyn Fft<f32>>,
}

thread_local! {
    static FFT_WORK: RefCell<Vec<Complex32>> = const { RefCell::new(Vec::new()) };
}

#[no_mangle]
pub extern "C" fn radio_dsp_fft_create(log2_size: u32) -> *mut RadioDSPFFT {
    let Some(size) = 1usize.checked_shl(log2_size) else {
        return std::ptr::null_mut();
    };
    if size > 1 << 23 {
        return std::ptr::null_mut();
    }
    let plan = FftPlanner::new().plan_fft_forward(size);
    Box::into_raw(Box::new(RadioDSPFFT { plan }))
}

/// # Safety
/// The handle must come from `radio_dsp_fft_create` and have no active callers.
#[no_mangle]
pub unsafe extern "C" fn radio_dsp_fft_destroy(fft: *mut RadioDSPFFT) {
    if !fft.is_null() {
        drop(Box::from_raw(fft));
    }
}

/// # Safety
/// `fft` must be live, and `i` and `q` must be disjoint writable buffers of the plan's length.
#[no_mangle]
pub unsafe extern "C" fn radio_dsp_fft_forward(fft: *const RadioDSPFFT, i: *mut f32, q: *mut f32) {
    let plan = &(*fft).plan;
    let size = plan.len();
    let i = std::slice::from_raw_parts_mut(i, size);
    let q = std::slice::from_raw_parts_mut(q, size);

    FFT_WORK.with_borrow_mut(|work| {
        let needed = size + plan.get_inplace_scratch_len();
        if work.len() < needed {
            work.resize(needed, Complex32::default());
        }
        let (signal, scratch) = work[..needed].split_at_mut(size);
        for ((value, &real), &imag) in signal.iter_mut().zip(i.iter()).zip(q.iter()) {
            *value = Complex32::new(real, imag);
        }
        plan.process_with_scratch(signal, scratch);
        for ((value, real), imag) in signal.iter().zip(i).zip(q) {
            *real = value.re;
            *imag = value.im;
        }
    });
}

/// # Safety
/// Input contains `count + 32` floats, coefficients contains 33 floats, and output contains
/// `count` floats. Output must be disjoint from both inputs. A zero count is a no-op.
#[no_mangle]
pub unsafe extern "C" fn radio_dsp_fir33(
    input: *const f32,
    coefficients: *const f32,
    output: *mut f32,
    count: usize,
) {
    if count == 0 {
        return;
    }
    let input = std::slice::from_raw_parts(input, count + 32);
    let coefficients = &*coefficients.cast::<[f32; 33]>();
    let output = std::slice::from_raw_parts_mut(output, count);
    correlate(input, coefficients, output);
}

/// # Safety
/// `taps` is positive. Input contains `count + taps - 1` floats, coefficients contains `taps`,
/// and output contains `count` floats and is disjoint from both inputs.
#[no_mangle]
pub unsafe extern "C" fn radio_dsp_fir(
    input: *const f32,
    coefficients: *const f32,
    output: *mut f32,
    count: usize,
    taps: usize,
) {
    if count == 0 {
        return;
    }
    let input = std::slice::from_raw_parts(input, count + taps - 1);
    let coefficients = std::slice::from_raw_parts(coefficients, taps);
    let output = std::slice::from_raw_parts_mut(output, count);
    correlate(input, coefficients, output);
}

#[inline]
fn correlate(input: &[f32], coefficients: &[f32], output: &mut [f32]) {
    let count = output.len();
    let mut chunks = output.chunks_exact_mut(32);
    for (block, destination) in chunks.by_ref().enumerate() {
        let mut sums = [0.0; 32];
        let start = block * 32;
        for (tap, &weight) in coefficients.iter().enumerate() {
            for (sum, &value) in sums.iter_mut().zip(&input[start + tap..start + tap + 32]) {
                *sum += value * weight;
            }
        }
        destination.copy_from_slice(&sums);
    }
    let tail = chunks.into_remainder();
    let start = count - tail.len();
    for (sample, destination) in tail.iter_mut().enumerate() {
        *destination = input[start + sample..][..coefficients.len()]
            .iter()
            .zip(coefficients)
            .map(|(value, weight)| value * weight)
            .sum();
    }
}
