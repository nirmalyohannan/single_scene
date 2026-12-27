# Models that are downloaded

`lib/smart/smart_models.dart` names each file with its exact version and SHA-256. They come from Google's collection [litert-community](https://huggingface.co/litert-community) on Hugging Face.

## The object tracker

`edgetam_S512_m2_fp16.task` (EdgeTAM, Apache 2.0) is an uncompressed archive made for MediaPipe. The app does not use MediaPipe's library (ADR 0007), so it takes the parts out by their place in the file and runs them itself, in `ObjectFinder.kt`:

| File | From byte | Length | What it is |
|---|---|---|---|
| `encoder.tflite` | 768 | 9978048 | Picture of 512 × 512 to features |
| `decoder.tflite` | 9978816 | 21556320 | Features, memories and touches to a mask, a score for "is it seen" and an object token |
| `memory.tflite` | 31535488 | 4099276 | Features and mask to a memory |
| `prompt.tflite` | 35660032 | 9660 | Touches to tokens. Runs on the processor |
| `no_mask.bin` | 35634832 | 1024 | 256 numbers that stand for "no mask given" |
| `positions.bin` | 35669721 | 1048576 | 32 × 32 × 256 numbers, the place of each feature |

For every frame: encode, decode with the memories of the first frame and of the one before, then make a memory of the result. The first frame uses the touches instead of memories.

A copy of this in Python was compared with MediaPipe 1.5.0, whose zoom into the object was turned off: the masks overlap by 94 to 98% (intersection over union), and by 88% in the worst frame. The app has no such zoom either, so small things are found less exactly.

With another version of the file, all places have to be found again.
