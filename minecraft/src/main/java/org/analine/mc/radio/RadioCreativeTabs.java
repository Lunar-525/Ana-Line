package org.analine.mc.radio;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import net.minecraft.network.chat.Component;
import net.minecraft.world.item.CreativeModeTab;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.level.block.Block;
import org.analine.mc.SignalTest;
import org.analine.mc.radio.pack.RadioPackEntry;
import org.analine.mc.radio.pack.RadioPackMeta;
import org.analine.mc.radio.pack.RadioPackRegistry;

/**
 * Builds Creative Inventory tabs for ANA-LINE, organized by Radio Pack.
 * - Core tab ("core"): built-in non-pack blocks (Repeater, Signal Test).
 * - Per-pack tabs ("pack_<packId>"): one tab per loaded Radio Pack (e.g. ANA-LINE Basic).
 */
public final class RadioCreativeTabs {
    public record TabSpec(String id, Component title, Block icon, List<Block> items) {
        public CreativeModeTab.Builder applyTo(CreativeModeTab.Builder builder) {
            return builder
                    .title(title)
                    .icon(() -> new ItemStack(icon))
                    .displayItems((params, output) -> {
                        for (Block b : items) {
                            output.accept(b);
                        }
                    });
        }
    }

    private RadioCreativeTabs() {}

    public static List<TabSpec> buildTabs() {
        List<TabSpec> tabs = new ArrayList<>();

        // 1. Core ANA-LINE tab (built-in core blocks)
        tabs.add(new TabSpec(
                "core",
                Component.translatableWithFallback("itemGroup.analine.core", "ANA-LINE"),
                RadioBlocks.REPEATER_BLOCK,
                List.of(RadioBlocks.REPEATER_BLOCK, SignalTest.BLOCK)
        ));

        // 2. One tab per loaded Radio Pack (e.g. Basic 1.0.0)
        Set<Block> assigned = new LinkedHashSet<>();
        for (RadioPackMeta meta : RadioPackRegistry.packs()) {
            List<RadioPackEntry> packEntries = new ArrayList<>();
            for (RadioPackEntry entry : RadioPackRegistry.all()) {
                if (meta.packId().equals(entry.packId())) {
                    packEntries.add(entry);
                }
            }
            packEntries.sort(Comparator
                    .comparingInt((RadioPackEntry e) -> e.id().contains("creative_") ? 0 : 1)
                    .thenComparingInt(e -> roleOrder(e.spec().role()))
                    .thenComparing(RadioPackEntry::id));

            List<Block> items = new ArrayList<>();
            Block icon = null;
            for (RadioPackEntry entry : packEntries) {
                Block block = RadioBlocks.blockForKind(entry.id());
                if (block != null && !items.contains(block)) {
                    items.add(block);
                    assigned.add(block);
                    if (icon == null && entry.spec().role() == RadioDeviceSpec.Role.TRX) {
                        icon = block;
                    }
                }
            }
            if (!items.isEmpty()) {
                if (icon == null) {
                    icon = items.get(0);
                }
                tabs.add(new TabSpec(
                        "pack_" + meta.packId(),
                        Component.translatableWithFallback("itemGroup.analine.pack." + meta.packId(), meta.name()),
                        icon,
                        items
                ));
            }
        }

        // Fallback: ensure Creative TX/RX are always present even if Basic pack failed to load
        if (!assigned.contains(RadioBlocks.CREATIVE_TX_BLOCK) || !assigned.contains(RadioBlocks.CREATIVE_RX_BLOCK)) {
            List<Block> fallback = new ArrayList<>();
            if (!assigned.contains(RadioBlocks.CREATIVE_TX_BLOCK)) fallback.add(RadioBlocks.CREATIVE_TX_BLOCK);
            if (!assigned.contains(RadioBlocks.CREATIVE_RX_BLOCK)) fallback.add(RadioBlocks.CREATIVE_RX_BLOCK);
            for (RadioBlocks.BasicBlockDef def : RadioBlocks.BASIC_BLOCKS) {
                if (!assigned.contains(def.block())) fallback.add(def.block());
            }
            if (!fallback.isEmpty()) {
                tabs.add(new TabSpec(
                        "pack_basic",
                        Component.translatableWithFallback("itemGroup.analine.pack.basic", "ANA-LINE: Basic"),
                        fallback.get(0),
                        fallback
                ));
            }
        }

        return tabs;
    }

    private static int roleOrder(RadioDeviceSpec.Role role) {
        return switch (role) {
            case TX -> 0;
            case RX -> 1;
            case TRX -> 2;
        };
    }
}
