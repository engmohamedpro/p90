"""Extract single-person video pose landmarks for offline motion processing."""

import argparse
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    import cv2
    import mediapipe as mp

    cap = cv2.VideoCapture(str(args.video))
    if not cap.isOpened():
        raise SystemExit(f"Cannot open video: {args.video}")
    fps = cap.get(cv2.CAP_PROP_FPS)
    if not 0 < fps < 1000:
        cap.release()
        raise SystemExit("Video has no usable frame rate")

    def landmarks(points):
        if points is None:
            return None
        return [[p.x, p.y, p.z, p.visibility] for p in points.landmark]

    frames = []
    try:
        with mp.solutions.pose.Pose(static_image_mode=False, model_complexity=1,
                                    smooth_landmarks=True, enable_segmentation=False) as pose:
            while True:
                ok, frame = cap.read()
                if not ok:
                    break
                result = pose.process(cv2.cvtColor(frame, cv2.COLOR_BGR2RGB))
                index = len(frames)
                frames.append({"time": index / fps,
                               "world": landmarks(result.pose_world_landmarks),
                               "image": landmarks(result.pose_landmarks)})
    finally:
        cap.release()
    if not frames:
        raise SystemExit("Video contained no readable frames")
    payload = {"format": "mediapipe_pose_v1", "fps": fps,
               "landmark_order": [p.name for p in mp.solutions.pose.PoseLandmark],
               "frames": frames}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(payload, separators=(",", ":")), encoding="utf-8")
    detected = sum(f["world"] is not None for f in frames)
    print(f"Saved {detected}/{len(frames)} frames with poses to {args.output}")


if __name__ == "__main__":
    main()
