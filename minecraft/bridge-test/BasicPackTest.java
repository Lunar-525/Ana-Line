import java.nio.file.Path;
import java.util.*;
import org.analine.mc.radio.*;
import org.analine.mc.radio.pack.*;

public class BasicPackTest {
    public static void main(String[] args) {
        if (args.length == 0) throw new IllegalArgumentException("Expected isolated pack directory");
        for (String dir : args) {
            RadioPackRegistry.reload(Path.of(dir));
            if (!RadioPackRegistry.errors().isEmpty() || RadioPackRegistry.packs().size() != 1
                    || RadioPackRegistry.all().size() != 12)
                throw new AssertionError(RadioPackRegistry.errors() + " count=" + RadioPackRegistry.all().size());
            Map<String, Integer> counts = new TreeMap<>();
            for (RadioPackEntry entry : RadioPackRegistry.all()) {
                var d = RadioPackRegistry.createInitialData(entry.id(), UUID.randomUUID());
                if (!entry.packId().equals("basic") || !RadioDeviceRegistry.get(entry.id()).supports(d)
                        || !entry.modelId().equals(entry.id().replace(":", ":block/"))
                        || !d.kind().equals(entry.id()) || d.frequencyHz() != entry.defaultRxFrequencyHz()
                        || d.txFrequencyHz() != entry.defaultTxFrequencyHz()
                        || !d.mode().equals(entry.defaultMode()) || !d.antennaType().equals(entry.defaultAntenna()))
                    throw new AssertionError(entry.id());
                counts.merge(d.role().name(), 1, Integer::sum);
            }
            if (!counts.equals(Map.of("TX",4,"RX",4,"TRX",4))) throw new AssertionError(counts);
            for (String role : counts.keySet()) {
                var creative = RadioPackRegistry.get("analine:creative_" + role.toLowerCase(Locale.ROOT));
                if (!creative.spec().role().name().equals(role)
                        || !creative.spec().allowedModes().equals(Arrays.asList(RadioDeviceData.MODES))
                        || !creative.spec().allowedAntennas().equals(Arrays.asList(RadioDeviceData.ANTENNA_TYPES)))
                    throw new AssertionError(role);
            }
            System.out.println(dir + " " + counts + " OK");
        }
    }
}
