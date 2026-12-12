# The runner these scripts build, sourced by them: CrossOver source version
# and our revision. Raise REVISION for a new build of the same sources (new
# patches, components); the id names the folder, archive and release.
CX_VERSION=26.3.0
REVISION=12 # r12: libinotify-kqueue (folder changes); 0058 ncrypt keeps named keys, 0059 reports one it can't keep, 0060 debug output to REFRACT_DEBUG_LOG
ID=cx-$CX_VERSION-r$REVISION
