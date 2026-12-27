## How it works

A 4-lane int8 dot-product tile (the kernel of an attention score),
built as an *observable* accelerator: besides the score, it reports
which lane contributed most (the "dominant" lane), how often each
lane dominated, how many lanes were gated off, and saturation counts.
Lanes can be gated individually (`lane_en = 0`), which zeroes their
contribution and is counted, as a low-power control knob.

One operation takes 4 lane beats. Each beat is loaded in two writes:
first `q_i`, then `k_i` (which fires the beat). After the 4th beat,
`valid_out` pulses for one cycle and the score / monitor bytes can
be read.

### Pins

- `ui_in[7:0]` data byte in (`q_i` or `k_i`)
- `uio_in[0]` write strobe (rising edge loads `ui_in`)
- `uio_in[1]` 0 = load `q_i`, 1 = load `k_i` and fire the beat
- `uio_in[2]` `lane_en` for the beat fired by the `k_i` write;
  also latched as monitor page bit on `q_i` writes
- `uio_in[3]` output select: 0 = score byte, 1 = monitor byte
- `uio_in[6:4]` monitor select (low bits); in score mode,
  `uio_in[6]` selects the high score byte
- `uo_out[7:0]` selected output byte
- `uio_out[7]` `valid_out` (1 cycle after the 4th beat)

### Monitor map (page = bit latched on `q_i` writes)

Page 0: op count lo/hi, gated-lane cycles lo/hi, saturation count
lo/hi, scaled score (score >> 8, saturated to int8),
`{dominant_valid, dominant, last_mask, 0}`.

Page 1: dominant histogram per lane (8-bit saturating), last-4
dominant history (2 bits each), per-lane gated counts (nibbles,
saturating), score[17:10].

## How to test

For each of the 4 lanes: write `q_i` (strobe with `uio_in[1]=0`),
then write `k_i` (strobe with `uio_in[1]=1`, `uio_in[2]=lane_en`).
After the 4th `k_i` write, wait for `valid_out`, then read the score
low byte (`uio_in[3]=0`, `uio_in[6]=0`), high byte (`uio_in[6]=1`),
and monitor bytes (`uio_in[3]=1`, `uio_in[6:4]` = select).

Example: q = [3,3,3,3], k = [4,4,4,4], all lanes enabled gives
score 48, dominant lane 0.

## External hardware

None. A host that can toggle the input pins (the Tiny Tapeout demo
board switches, or a microcontroller) is enough.
