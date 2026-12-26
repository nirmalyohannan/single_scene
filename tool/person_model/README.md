# The model that finds people

`android/app/src/main/resources/person.tflite` is Google's MediaPipe selfie segmenter (Apache 2.0) from
<https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_segmenter/float16/latest/selfie_segmenter.tflite>.
One of its layers exists only in MediaPipe. `convert.py` turns that layer into the standard one, so that the small
LiteRT library can run it. `compare.py` shows that both give the same answers.

```sh
python3.12 -m venv env && env/bin/pip install mediapipe ai-edge-litert flatbuffers numpy pillow
env/bin/python convert.py selfie_segmenter.tflite person.tflite
env/bin/python compare.py selfie_segmenter.tflite person.tflite
```
