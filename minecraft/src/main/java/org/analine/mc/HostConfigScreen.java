package org.analine.mc;

import java.io.IOException;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.EditBox;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;

public final class HostConfigScreen extends Screen {
    private final Screen parent;
    private EditBox address;
    private String error = "";

    public HostConfigScreen(Screen parent) {
        super(Component.literal("ANA-LINE • Host"));
        this.parent = parent;
    }

    @Override
    protected void init() {
        int w = Math.min(width - 20, 320), x = (width - w) / 2, y = height / 2;
        String value = address == null ? HostSettings.read() : address.getValue();
        address = addRenderableWidget(new EditBox(font, x, y - 30, w, 20, Component.literal("Host URL")));
        address.setMaxLength(512);
        address.setValue(value);
        setInitialFocus(address);
        int size = (w - 8) / 3;
        addRenderableWidget(Button.builder(Component.translatable("gui.done"), b -> save())
                .bounds(x, y + 22, size, 20).build());
        addRenderableWidget(Button.builder(Component.translatable("controls.reset"), b -> address.setValue(HostSettings.DEFAULT))
                .bounds(x + size + 4, y + 22, size, 20).build());
        addRenderableWidget(Button.builder(Component.translatable("gui.cancel"), b -> onClose())
                .bounds(x + 2 * size + 8, y + 22, size, 20).build());
    }

    private void save() {
        try {
            HostSettings.save(address.getValue());
            onClose();
        } catch (IllegalArgumentException e) {
            error = "Use ws:// or wss:// without credentials, query or #";
        } catch (IOException e) {
            error = "Cannot write config/analine-host.txt";
        }
    }

    @Override
    public void onClose() {
        minecraft.setScreen(parent);
    }

    @Override
    public void render(GuiGraphics g, int mx, int my, float dt) {
        g.fill(0, 0, width, height, 0xE010161F);
        super.render(g, mx, my, dt);
        g.drawCenteredString(font, title, width / 2, height / 2 - 54, 0xFFFFFFFF);
        String hint = BridgeRuntime.urlOverride() == null ? "Singleplayer • Restart Minecraft to apply"
                : "Host overridden by JVM or environment";
        g.drawCenteredString(font, error.isEmpty() ? hint : error, width / 2, height / 2,
                error.isEmpty() ? 0xFF8BE9FD : 0xFFFF8888);
    }
}
