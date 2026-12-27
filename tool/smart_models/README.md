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

## The other models

These have one input and one output, and the app keeps each as `model.tflite`:

| Model | Input | Output |
|---|---|---|
| MiDaS small | 256 × 256, colours last | Nearness, larger is nearer |
| MI-GAN | 1 × 4 × 512 × 512: what is known minus 0.5, then colours from -1 to 1, 0 where unknown | 1 × 3 × 512 × 512, from -1 to 1 |
| Real-ESRGAN general x4v3 | 1 × 128 × 128 × 3, from 0 to 1 | 1 × 3 × 512 × 512 |
| NAFNet, width 32 | 1 × 3 × 256 × 256, from 0 to 1 | The same |

`Light.kt`, `People.kt` and `SoundModels.kt` show what CPGA-Net, DehazeFormer, MODNet, Selfie multiclass, CMGAN and TIGER-DnR take and give. The models for light only see a small copy of the picture; what they change is carried over to the full size, so no detail is lost. TIGER-DnR has three files: `speech.tflite`, `music.tflite` and `effects.tflite`.

## RIFE is changed after the download

The file gives a finished picture of 512 × 256. The app needs the movement instead, to make pictures of any size, so it changes five numbers of the file (`changes` in `SmartModel.between`). The output then has 5 channels: the movement to the first picture (x, y) and to the second (x, y), in pixels of the small picture, and how much the first one counts.

| Byte | Before | After | What it is |
|---|---|---|---|
| 2324 | 620 | 679 | The signature's output |
| 7292 | 620 | 679 | The graph's output |
| 2480 | 1201 | 1131 | How many operators run: the last ones make the picture |
| 17604, 17608 | 897, 898 | 588, 113 | What operator 1130 joins into tensor 679: movement and weight |

It runs on the processor with LiteRT's `Interpreter`, because the graphics chip of the Find X9 does not take it, and `CompiledModel` cannot run the changed file.

To run the model tests of `GpuTest` on a phone, copy each model's folder (`tracker`, `depth`, `eraser`, `enlarger`, `denoiser`) to the app's `files/models`. `SmartTest` uses `brightener`, `clearer`, `between`, `cutter`, `body`, `speech` and `splitter`, and test files in `/data/local/tmp/trial`: `voice.wav`, `voice_only.wav`, `mix.wav` and `person.png`. Without them those tests are skipped.
