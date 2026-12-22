# CMU Graphics Lab Motion Capture Database

P90 uses motion derived from the CMU Graphics Lab Motion Capture Database:
gait reference measurements and curves, soccer-kick reference metrics, and
retargeted animation clips baked into
`models/P90_Character_Runtime/P90_Character_CMU.glb`.

## Source and conversion

- Original database: https://mocap.cs.cmu.edu/
- Registry record: https://www.re3data.org/repository/r3d100012183
- BVH conversion: Bruce Hahne (2010), mirrored at
  https://github.com/una-dinosauria/cmu-mocap

The original CMU database is distributed in ASF/AMC format. The BVH files
used by the P90 tools are the Hahne conversion, not files authored by P90.

## CMU usage terms

The CMU database page describes the motions as free for all uses and states
that they may be included in commercially-sold products. It also explicitly
prohibits reselling the motion data directly, **even in converted form**.

Practical rule for P90: the retargeted clips may ship as an integrated part
of the playable game, but do not sell or publish the CMU motion data as a
standalone dataset, clip pack, or downloadable motion library. Retargeting
or changing file format does not turn the source motion into independently
resellable data.

The raw BVH source files are kept locally under
`tools/mocap/source/` and are gitignored; they are not included in this
repository. The repository does include the baked character asset and
derived reference JSON used by the game.

## Acknowledgment

For publications reporting results obtained using this data, CMU requests
that the published paper be sent to jkh+mocap@cs.cmu.edu and that this
acknowledgment be included:

> The data used in this project was obtained from mocap.cs.cmu.edu. The
> database was created with funding from NSF EIA-0196217.

P90 also includes this acknowledgment in its credits as a courtesy.

The CMU database and its motion data remain the work of their respective
creators. This notice documents the source and usage terms; it does not
claim ownership of the dataset or grant rights beyond CMU's stated terms.
