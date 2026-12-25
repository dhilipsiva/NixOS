# The same installed root and ESP across native NVMe and virtual SCSI.
# No disk numbering, partitioning, formatting or swap activation.
{
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/664a9ddf-4ff2-47f8-90b5-65d449dfbca7";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/85B9-1188";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };
  swapDevices = [ ];
}
