# Rexy

The built-in Rexy pet: ten 256 × 256 PNG frames, one per file named in its
moods. `scripts/embed-pet-art.sh` embeds them in
`Sources/RexLightsCore/RexyArt.swift`; run it after changing anything here.

How they were made: the original vector Rexy, without outlines or face, was
redrawn as a clay toy with Stable Diffusion XL base 1.0 and the SDXL depth
ControlNet (both CreativeML Open RAIL++-M), guided by a depth map built from
its shapes. The background was removed, and the faces and the status marks
(Zz, !, ✕, stars, ?) are the original vector drawings laid on top. The second
frame of "happy" and "needs you" was redrawn from the first so the pair matches.
