use analine_radio_dsp::{
    radio_dsp_fft_create, radio_dsp_fft_destroy, radio_dsp_fft_forward, radio_dsp_fir,
    radio_dsp_fir33,
};
use std::ffi::{c_char, c_void};
use std::hint::black_box;
use std::time::Instant;

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryW(path: *const u16) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
}

type CppFft = unsafe extern "C" fn(*mut f32, *mut f32, i32);
type CppFir = unsafe extern "C" fn(*const f32, *const f32, *mut f32, i32, i32);

fn load_cpp() -> (CppFft, CppFir) {
    use std::os::windows::ffi::OsStrExt;
    let path = std::env::args_os()
        .nth(1)
        .expect("expected C++ benchmark DLL path");
    let path: Vec<_> = path.encode_wide().chain([0]).collect();
    unsafe {
        let library = LoadLibraryW(path.as_ptr());
        assert!(
            !library.is_null(),
            "could not load C++ benchmark DLL: {}",
            std::io::Error::last_os_error()
        );
        let fft = GetProcAddress(library, c"benchmark_fft".as_ptr());
        let fir = GetProcAddress(library, c"benchmark_fir".as_ptr());
        assert!(
            !fft.is_null() && !fir.is_null(),
            "missing benchmark exports"
        );
        (
            std::mem::transmute::<_, CppFft>(fft),
            std::mem::transmute::<_, CppFir>(fir),
        )
    }
}

fn compare(label: &str, iterations: usize, mut cpp: impl FnMut(), mut rust: impl FnMut()) {
    fn sample(iterations: usize, run: &mut impl FnMut()) -> f64 {
        let start = Instant::now();
        for _ in 0..iterations {
            run();
        }
        start.elapsed().as_secs_f64() * 1e6 / iterations as f64
    }
    for _ in 0..32 {
        cpp();
        rust();
    }
    let mut a = Vec::new();
    let mut b = Vec::new();
    for round in 0..11 {
        if round % 2 == 0 {
            a.push(sample(iterations, &mut cpp));
            b.push(sample(iterations, &mut rust));
        } else {
            b.push(sample(iterations, &mut rust));
            a.push(sample(iterations, &mut cpp));
        }
    }
    a.sort_by(f64::total_cmp);
    b.sort_by(f64::total_cmp);
    let (cpp, rust) = (a[5], b[5]);
    println!(
        "{label:22} C++ {cpp:9.3} us  Rust {rust:9.3} us  Rust/C++ {:5.2}x",
        rust / cpp
    );
}

fn input(count: usize, mut seed: u32) -> Vec<f32> {
    (0..count)
        .map(|_| {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 8) as f32 * (1.0 / 8388608.0) - 1.0
        })
        .collect()
}

fn fft_benchmark(cpp: CppFft, size: usize) {
    let i = input(size, 1);
    let q = input(size, 2);
    let mut re = i.clone();
    let mut im = q.clone();
    let mut rust_re = i.clone();
    let mut rust_im = q.clone();
    let log2 = size.ilog2() as i32;
    let plan = radio_dsp_fft_create(log2 as u32);
    assert!(!plan.is_null());

    unsafe { cpp(re.as_mut_ptr(), im.as_mut_ptr(), log2) };
    unsafe { radio_dsp_fft_forward(plan, rust_re.as_mut_ptr(), rust_im.as_mut_ptr()) };
    for ((&a_re, &a_im), (&b_re, &b_im)) in re.iter().zip(&im).zip(rust_re.iter().zip(&rust_im)) {
        assert!(
            (a_re - b_re).abs().max((a_im - b_im).abs()) < 0.0002,
            "FFT mismatch at size {size}"
        );
    }

    compare(
        &format!("FFT {size} split I/Q"),
        4000,
        || {
            re.copy_from_slice(black_box(&i));
            im.copy_from_slice(black_box(&q));
            unsafe { cpp(re.as_mut_ptr(), im.as_mut_ptr(), log2) };
            black_box((&re, &im));
        },
        || {
            rust_re.copy_from_slice(black_box(&i));
            rust_im.copy_from_slice(black_box(&q));
            unsafe { radio_dsp_fft_forward(plan, rust_re.as_mut_ptr(), rust_im.as_mut_ptr()) };
            black_box((&rust_re, &rust_im));
        },
    );
    unsafe { radio_dsp_fft_destroy(plan) };
}

fn fir_benchmark(cpp: CppFir, size: usize, tap_count: usize) {
    let signal = input(size + tap_count - 1, 3);
    let taps = input(tap_count, 4);
    let mut cpp_out = vec![0.0; size];
    let mut rust_out = vec![0.0; size];
    let run_cpp = |out: &mut [f32]| unsafe {
        cpp(
            signal.as_ptr(),
            taps.as_ptr(),
            out.as_mut_ptr(),
            out.len() as i32,
            tap_count as i32,
        );
    };
    let run_rust = |out: &mut [f32]| unsafe {
        if tap_count == 33 {
            radio_dsp_fir33(signal.as_ptr(), taps.as_ptr(), out.as_mut_ptr(), out.len());
        } else {
            radio_dsp_fir(
                signal.as_ptr(),
                taps.as_ptr(),
                out.as_mut_ptr(),
                out.len(),
                tap_count,
            );
        }
    };
    for count in [1, 16, 32, 48, size - 16, size] {
        run_cpp(&mut cpp_out[..count]);
        run_rust(&mut rust_out[..count]);
        for (&a, &b) in cpp_out[..count].iter().zip(&rust_out[..count]) {
            assert!((a - b).abs() < 0.00002, "FIR mismatch at size {count}");
        }
    }
    compare(
        &format!("FIR{tap_count} × {size}"),
        250,
        || {
            run_cpp(black_box(&mut cpp_out));
            black_box(&cpp_out);
        },
        || {
            run_rust(black_box(&mut rust_out));
            black_box(&rust_out);
        },
    );
}

fn main() {
    let (fft, fir) = load_cpp();
    println!(
        "AVX2: {}, FMA: {}",
        is_x86_feature_detected!("avx2"),
        is_x86_feature_detected!("fma")
    );
    for size in [32, 128, 256, 512, 1024, 2048] {
        fft_benchmark(fft, size);
    }
    fir_benchmark(fir, 16_384, 33);
    fir_benchmark(fir, 4096, 65);
    fir_benchmark(fir, 4096, 129);
}
