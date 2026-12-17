#[allow(dead_code)]
mod uru4500;

use std::io::{self, BufRead, Read, Write};
use std::ptr::{null, null_mut};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
};
use std::time::Duration;

use base64::{engine::general_purpose::STANDARD, Engine};
use fprint_pipeline::{
    fprint_core::{Minutia, Template},
    nbis_match_score, template_from_images, GrayImage,
};
use serde_json::{json, Value};
use uru4500::{Uru4500, IMAGE_HEIGHT, IMAGE_PPI, IMAGE_WIDTH};
use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    CM_Get_DevNode_Registry_PropertyW, CM_Get_Device_ID_ListW, CM_Get_Device_ID_List_SizeW,
    CM_Locate_DevNodeW, CM_DRP_SERVICE, CM_GETIDLIST_FILTER_ENUMERATOR,
    CM_GETIDLIST_FILTER_PRESENT, CM_LOCATE_DEVNODE_NORMAL, CR_SUCCESS,
};
use windows_sys::Win32::Foundation::LocalFree;
use windows_sys::Win32::Security::Cryptography::{
    CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
};
use zeroize::Zeroizing;

const MIN_MINUTIAE: usize = 20;
const MATCH_THRESHOLD: u32 = 40;
const FRAMES_PER_TOUCH: usize = 4;
const ENROLLMENT_TOUCHES: usize = 3;
const MAX_ENROLLMENT_SAMPLES: usize = 8;
type Sample = Vec<[i32; 3]>;
type Samples = Vec<Sample>;
type Failure = &'static str;

fn reader_error(error: uru4500::Error) -> Failure {
    match error {
        uru4500::Error::NotFound => "DigitalPersona 4500 not detected. Plug it into USB.",
        uru4500::Error::Usb(_) => "Could not open the DigitalPersona 4500. Check that its USB driver is WinUSB and the reader is free.",
        _ => "The DigitalPersona 4500 did not respond. Reconnect it and retry.",
    }
}

fn reader_driver() -> Option<String> {
    let usb = [b'U' as u16, b'S' as u16, b'B' as u16, 0];
    let flags = CM_GETIDLIST_FILTER_ENUMERATOR | CM_GETIDLIST_FILTER_PRESENT;
    let mut length = 0;
    if unsafe { CM_Get_Device_ID_List_SizeW(&mut length, usb.as_ptr(), flags) } != CR_SUCCESS {
        return None;
    }
    let mut ids = vec![0u16; length as usize];
    if unsafe { CM_Get_Device_ID_ListW(usb.as_ptr(), ids.as_mut_ptr(), length, flags) }
        != CR_SUCCESS
    {
        return None;
    }
    let target: Vec<u16> = "USB\\VID_05BA&PID_000A\\".encode_utf16().collect();
    for id in ids.split_inclusive(|unit| *unit == 0) {
        if !id.starts_with(&target) {
            continue;
        }
        let mut device = 0;
        let mut service = [0u16; 128];
        let mut bytes = std::mem::size_of_val(&service) as u32;
        if unsafe { CM_Locate_DevNodeW(&mut device, id.as_ptr(), CM_LOCATE_DEVNODE_NORMAL) }
            == CR_SUCCESS
            && unsafe {
                CM_Get_DevNode_Registry_PropertyW(
                    device,
                    CM_DRP_SERVICE,
                    null_mut(),
                    service.as_mut_ptr().cast(),
                    &mut bytes,
                    0,
                )
            } == CR_SUCCESS
        {
            let end = service
                .iter()
                .position(|unit| *unit == 0)
                .unwrap_or(service.len());
            return Some(String::from_utf16_lossy(&service[..end]));
        }
        return Some(String::new());
    }
    None
}

fn with_reader<T>(
    operation: impl FnOnce(&mut Uru4500) -> Result<T, Failure>,
) -> Result<T, Failure> {
    if let Some(driver) = reader_driver() {
        if !driver.eq_ignore_ascii_case("WinUSB") {
            return Err("Windows sees the DigitalPersona 4500, but WinUSB is not installed for it. In Device Manager, select Microsoft's WinUsb Device driver.");
        }
    }
    let mut reader = Uru4500::open().map_err(reader_error)?;
    let result = reader
        .init()
        .map_err(reader_error)
        .and_then(|_| operation(&mut reader));
    let _ = reader.power_off();
    result
}

fn capture(enrollment: bool, cancellation: Option<&AtomicBool>) -> Result<Value, Failure> {
    let cancelled = || cancellation.is_some_and(|flag| flag.load(Ordering::Relaxed));
    let touch_timeout = cancellation.is_none().then_some(Duration::from_secs(8));
    let lift_timeout = cancellation.is_none().then_some(Duration::from_secs(10));
    with_reader(|reader| {
        match reader.await_finger_on(touch_timeout, cancelled) {
            Ok(true) => (),
            Ok(false) => return Ok(Value::Null),
            Err(uru4500::Error::Timeout(_)) => return Ok(Value::Null),
            Err(error) => return Err(reader_error(error)),
        }
        // Wait briefly for the finger to settle after the first contact interrupt.
        std::thread::sleep(Duration::from_millis(160));
        let frames = Zeroizing::new(
            reader
                .capture_frames(FRAMES_PER_TOUCH)
                .map_err(reader_error)?,
        );
        if cancelled() {
            return Ok(Value::Null);
        }
        reader.arm_finger_off().map_err(reader_error)?;
        println!(r#"{{"progress":"lift"}}"#);
        io::stdout()
            .flush()
            .map_err(|_| "Could not report scan progress.")?;
        match reader.await_finger_off(lift_timeout, cancelled) {
            Ok(true) => (),
            Ok(false) => return Ok(Value::Null),
            Err(uru4500::Error::Timeout(_)) => {
                return Ok(json!({"retry": "Lift your finger fully before retrying."}));
            }
            Err(error) => return Err(reader_error(error)),
        }
        let mut candidates = Zeroizing::new(Samples::new());
        for frame in frames.iter() {
            let image = GrayImage::new(frame, IMAGE_WIDTH, IMAGE_HEIGHT, IMAGE_PPI)
                .map_err(|_| "Invalid image from the DigitalPersona reader.")?;
            if let Template::Nbis(samples) = template_from_images(&[image]) {
                for sample in samples {
                    if sample.len() >= MIN_MINUTIAE {
                        candidates.push(
                            sample
                                .iter()
                                .map(|point| {
                                    [
                                        i32::from(point.x),
                                        i32::from(point.y),
                                        i32::from(point.theta),
                                    ]
                                })
                                .collect(),
                        );
                    }
                }
            }
        }
        if enrollment {
            return single_touch_enrollment(&candidates, &sample_scores(&candidates));
        }
        if candidates.is_empty() {
            return Ok(json!({
                "retry": "The scan was unclear. Place your finger flat on the sensor and try again."
            }));
        }
        let encoded = Zeroizing::new(
            serde_json::to_vec(&*candidates)
                .map_err(|_| "Could not encode the fingerprint scan.")?,
        );
        Ok(json!(STANDARD.encode(&*encoded)))
    })
}

fn wait_for_capture(enrollment: bool) -> Result<Value, Failure> {
    let cancellation = Arc::new(AtomicBool::new(false));
    let monitor = Arc::clone(&cancellation);
    std::thread::spawn(move || {
        // Closing the input pipe cancels the scan, including when Shiftline exits.
        let _ = io::stdin().read(&mut [0u8; 1]);
        monitor.store(true, Ordering::Relaxed);
    });
    capture(enrollment, Some(&cancellation))
}

fn single_touch_enrollment(candidates: &[Sample], scores: &[Vec<u32>]) -> Result<Value, Failure> {
    let group = strongest_group(scores);
    if group.len() < 2 {
        return Ok(json!({
            "retry": "Hold the same finger flat and still until the reader asks you to lift it."
        }));
    }
    let sample = Zeroizing::new(
        serde_json::to_vec(&candidates[group[0]])
            .map_err(|_| "Could not encode the fingerprint sample.")?,
    );
    let confirmed = Zeroizing::new(
        group
            .iter()
            .map(|&index| candidates[index].clone())
            .collect::<Samples>(),
    );
    let template = seal_template(&confirmed)?;
    Ok(json!({"sample": STANDARD.encode(&*sample), "template": template}))
}

fn protect(data: &[u8], encrypt: bool) -> Result<Zeroizing<Vec<u8>>, Failure> {
    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(data.len()).map_err(|_| "Invalid fingerprint data length.")?,
        pbData: data.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: null_mut(),
    };
    let result = unsafe {
        if encrypt {
            CryptProtectData(
                &input,
                null(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        }
    };
    if result == 0 || output.pbData.is_null() {
        return Err("Windows could not protect or unlock this fingerprint template.");
    }
    let bytes = unsafe {
        let buffer = std::slice::from_raw_parts_mut(output.pbData, output.cbData as usize);
        let copied = Zeroizing::new(buffer.to_vec());
        zeroize::Zeroize::zeroize(buffer);
        LocalFree(output.pbData.cast());
        copied
    };
    Ok(bytes)
}

fn decode_sample(encoded: &Value) -> Result<Sample, Failure> {
    let bytes = decode_features(encoded)?;
    let points: Sample =
        serde_json::from_slice(&bytes).map_err(|_| "Invalid fingerprint sample.")?;
    if !valid_sample(&points) {
        return Err("Invalid fingerprint feature count.");
    }
    Ok(points)
}

fn decode_features(encoded: &Value) -> Result<Zeroizing<Vec<u8>>, Failure> {
    let encoded = encoded
        .as_str()
        .ok_or("Invalid encoded fingerprint sample.")?;
    STANDARD
        .decode(encoded)
        .map(Zeroizing::new)
        .map_err(|_| "Invalid encoded fingerprint sample.")
}

fn valid_sample(sample: &Sample) -> bool {
    (MIN_MINUTIAE..=1024).contains(&sample.len())
}

fn decode_probe(encoded: &Value) -> Result<Samples, Failure> {
    let bytes = decode_features(encoded)?;
    let samples: Samples =
        match serde_json::from_slice::<Samples>(&bytes) {
            Ok(samples) => samples,
            // Enrollment and older readers send one frame using the same wire field.
            Err(_) => vec![serde_json::from_slice::<Sample>(&bytes)
                .map_err(|_| "Invalid fingerprint scan.")?],
        };
    if samples.is_empty() || samples.len() > FRAMES_PER_TOUCH || !samples.iter().all(valid_sample) {
        return Err("Invalid fingerprint scan.");
    }
    Ok(samples)
}

fn template(samples: &[Sample]) -> Template {
    Template::Nbis(
        samples
            .iter()
            .map(|sample| {
                sample
                    .iter()
                    .map(|&[x, y, theta]| Minutia::from_xyt(x, y, theta))
                    .collect()
            })
            .collect(),
    )
}

fn sample_scores(samples: &[Sample]) -> Vec<Vec<u32>> {
    let templates: Vec<_> = samples
        .iter()
        .map(|sample| template(std::slice::from_ref(sample)))
        .collect();
    let mut scores = vec![vec![0; templates.len()]; templates.len()];
    for index in 0..templates.len() {
        for other in 0..index {
            let score = nbis_match_score(&templates[index], &templates[other])
                .score()
                .unwrap_or(0);
            scores[index][other] = score;
            scores[other][index] = score;
        }
    }
    scores
}

fn strongest_group(scores: &[Vec<u32>]) -> Vec<usize> {
    let mut best = Vec::new();
    let mut best_rank = (0, 0);
    for (anchor, row) in scores.iter().enumerate() {
        let mut supporting: Vec<_> = row
            .iter()
            .copied()
            .enumerate()
            .filter(|&(index, score)| index != anchor && score >= MATCH_THRESHOLD)
            .collect();
        supporting.sort_unstable_by(|(left_index, left_score), (right_index, right_score)| {
            right_score
                .cmp(left_score)
                .then(right_index.cmp(left_index))
        });
        supporting.truncate(ENROLLMENT_TOUCHES - 1);
        let rank = (
            supporting.len() + 1,
            supporting.iter().map(|&(_, score)| score).sum::<u32>(),
        );
        if rank >= best_rank {
            best_rank = rank;
            best = std::iter::once(anchor)
                .chain(supporting.into_iter().map(|(index, _)| index))
                .collect();
        }
    }
    best
}

fn enrollment_progress(request: &Value) -> Result<Value, Failure> {
    let inputs = request["samples"]
        .as_array()
        .ok_or("Missing fingerprint samples.")?;
    if inputs.len() > MAX_ENROLLMENT_SAMPLES {
        return Err("Too many fingerprint samples.");
    }
    let points = Zeroizing::new(
        inputs
            .iter()
            .map(decode_sample)
            .collect::<Result<Samples, Failure>>()?,
    );
    let group = strongest_group(&sample_scores(&points));
    if group.len() < ENROLLMENT_TOUCHES {
        let discard = if inputs.len() == MAX_ENROLLMENT_SAMPLES {
            (0..inputs.len()).find(|index| !group.contains(index))
        } else {
            None
        };
        return Ok(json!({
            "confirmed": group.len(), "required": ENROLLMENT_TOUCHES, "discard": discard
        }));
    }
    let confirmed = Zeroizing::new(
        group
            .iter()
            .map(|&index| points[index].clone())
            .collect::<Samples>(),
    );
    let protected = seal_template(&confirmed)?;
    Ok(json!({
        "confirmed": group.len(), "required": ENROLLMENT_TOUCHES,
        "template": protected
    }))
}

fn seal_template(samples: &[Sample]) -> Result<String, Failure> {
    let data = Zeroizing::new(
        serde_json::to_vec(samples).map_err(|_| "Could not encode the enrollment.")?,
    );
    Ok(STANDARD.encode(&*protect(&data, true)?))
}

fn enroll(request: &Value) -> Result<Value, Failure> {
    Ok(enrollment_progress(request)?["template"].take())
}

fn identify_detail(request: &Value) -> Result<Value, Failure> {
    let samples = Zeroizing::new(decode_probe(&request["sample"])?);
    let scanned = template(&samples);
    let gallery = request["templates"]
        .as_object()
        .ok_or("Missing fingerprint gallery.")?;
    let mut matched = None;
    for (id, value) in gallery {
        let protected_templates = value
            .as_array()
            .ok_or("Invalid fingerprint gallery entry.")?;
        let mut best: Option<(u32, Option<usize>)> = None;
        for (slot, value) in protected_templates.iter().enumerate() {
            let encoded = value
                .as_str()
                .ok_or("Invalid encrypted fingerprint template.")?;
            let encrypted = STANDARD
                .decode(encoded)
                .map_err(|_| "Invalid encrypted fingerprint template.")?;
            let plaintext = protect(&encrypted, false)?;
            let samples: Zeroizing<Samples> = Zeroizing::new(
                serde_json::from_slice(&plaintext)
                    .map_err(|_| "Invalid saved fingerprint template.")?,
            );
            if let Some(score) = nbis_match_score(&template(&samples), &scanned).score() {
                if score >= MATCH_THRESHOLD {
                    match best {
                        Some((previous, _)) if previous > score => (),
                        Some((previous, _)) if previous == score => best = Some((score, None)),
                        _ => best = Some((score, Some(slot))),
                    }
                }
            }
        }
        if let Some((_, slot)) = best {
            if matched.is_some() {
                return Err(
                    "More than one employee matched. Ask an administrator to review enrollment.",
                );
            }
            matched = Some(json!({"id": id, "slot": slot}));
        }
    }
    Ok(matched.unwrap_or(Value::Null))
}

fn identify(request: &Value) -> Result<Value, Failure> {
    Ok(identify_detail(request)?["id"].take())
}

fn run(request: &Value) -> Result<Value, Failure> {
    match request["operation"].as_str() {
        Some("check") => with_reader(|_| Ok(Value::Bool(true))),
        Some("capture") => capture(false, None),
        Some("capture_enrollment") => capture(true, None),
        Some("wait_capture") => wait_for_capture(false),
        Some("wait_enrollment") => wait_for_capture(true),
        Some("enroll") => enroll(request),
        Some("enrollment_progress") => enrollment_progress(request),
        Some("identify") => identify(request),
        Some("identify_detail") => identify_detail(request),
        _ => Err("Unknown fingerprint operation."),
    }
}

fn main() {
    let mut input = Zeroizing::new(Vec::new());
    let read_result = io::stdin()
        .lock()
        .take(4 * 1024 * 1024)
        .read_until(b'\n', &mut input);
    let result = read_result
        .map_err(|_| "Could not read the fingerprint operation.")
        .and_then(|_| {
            serde_json::from_slice::<Value>(&input).map_err(|_| "Invalid fingerprint operation.")
        })
        .and_then(|request| run(&request));
    let response = match result {
        Ok(value) => json!({"result": value}),
        Err(error) => json!({"error": error}),
    };
    let mut output = io::stdout().lock();
    let _ = serde_json::to_writer(&mut output, &response);
    let _ = output.flush();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn protects_and_recovers_local_templates() {
        let sample = b"synthetic fingerprint data";
        let encrypted = protect(sample, true).unwrap();
        assert_ne!(&*encrypted, sample);
        assert_eq!(&*protect(&encrypted, false).unwrap(), sample);
    }

    #[test]
    fn enrollment_ignores_an_outlier_that_arrived_first() {
        let scores = vec![
            vec![0, 4, 7, 9],
            vec![4, 0, 59, 53],
            vec![7, 59, 0, 29],
            vec![9, 53, 29, 0],
        ];
        assert_eq!(strongest_group(&scores), vec![1, 2, 3]);
    }

    #[test]
    fn unrelated_touches_do_not_form_an_enrollment() {
        let scores = vec![vec![0, 19, 4], vec![19, 0, 39], vec![4, 39, 0]];
        assert_eq!(strongest_group(&scores).len(), 1);
        assert_eq!(enroll(&json!({"samples": []})).unwrap(), Value::Null);
    }

    #[test]
    fn keeps_the_consistent_pair_when_the_latest_touch_misses() {
        let scores = vec![vec![0, 65, 5], vec![65, 0, 21], vec![5, 21, 0]];
        let group = strongest_group(&scores);
        assert_eq!(group.len(), 2);
        assert!(!group.contains(&2));
    }

    #[test]
    fn consistent_samples_produce_a_template_the_station_can_read() {
        let points: Sample = (0..36)
            .map(|i| [50 + (i * 73 % 190), 40 + (i * 91 % 200), i * 47 % 360])
            .collect();
        let sample = STANDARD.encode(serde_json::to_vec(&points).unwrap());
        let request = json!({"samples": [sample, sample, sample]});
        let progress = enrollment_progress(&request).unwrap();
        assert_eq!(progress["confirmed"], ENROLLMENT_TOUCHES);
        let protected = progress["template"].as_str().unwrap();
        let result = identify(&json!({
            "sample": sample, "templates": {"FP-0001": [protected]}
        }))
        .unwrap();
        assert_eq!(result, "FP-0001");
        assert!(enroll(&request).unwrap().is_string());

        let frames = vec![points.clone(), points];
        let placement = single_touch_enrollment(&frames, &sample_scores(&frames)).unwrap();
        assert_eq!(
            identify(&json!({
                "sample": placement["sample"], "templates": {"FP-0001": [placement["template"]]}
            }))
            .unwrap(),
            "FP-0001"
        );
        assert!(single_touch_enrollment(&frames[..1], &[vec![0]]).unwrap()["retry"].is_string());
    }

    #[test]
    fn identifies_a_valid_later_frame_with_an_existing_enrollment() {
        let matching: Sample = (0..36)
            .map(|i| [50 + (i * 73 % 190), 40 + (i * 91 % 200), i * 47 % 360])
            .collect();
        let rejected: Sample = (0..MIN_MINUTIAE as i32)
            .map(|i| [10 + i * 12, 10 + (i * 41 % 180), i * 53 % 360])
            .collect();
        let protected = seal_template(std::slice::from_ref(&matching)).unwrap();
        let gallery = json!({"employee": [protected]});
        let encode = |sample: &Value| STANDARD.encode(serde_json::to_vec(sample).unwrap());
        assert_eq!(
            identify(&json!({"sample": encode(&json!(rejected)), "templates": gallery})).unwrap(),
            Value::Null
        );
        let probe = encode(&json!([rejected, matching]));
        assert_eq!(
            identify(&json!({"sample": probe, "templates": gallery})).unwrap(),
            "employee"
        );
        let other_finger = seal_template(&[rejected]).unwrap();
        let detail = identify_detail(&json!({
            "sample": encode(&json!(matching)),
            "templates": {"employee": [other_finger, protected]},
        }))
        .unwrap();
        assert_eq!(detail, json!({"id": "employee", "slot": 1}));
    }
}
