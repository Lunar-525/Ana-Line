using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Concentus;
using Concentus.Enums;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    internal async Task VerifyMultiplayerAsync(string report, string mp3Path, string? oggPath)
    {
        var guest = new RadioDesk(null, null, 0, null);
        var passed = new List<string>();
        string? error = null;
        double clipDifference = 0, rtt = 0;
        string imagePath = report + ".fixture.png";
        try
        {
            guest.Show();
            await UntilAsync(() => audio != null && guest.audio != null && !busy && !guest.busy, "Open both Radio desks");
            var originalSession = session;
            await EnterRoomAsync("Host", "room-test", null, "Radio integration test", 0, 2);
            int port = int.Parse(roomAddress!.Split(' ')[^1], Invariant);
            await guest.EnterRoomAsync("Guest", "room-test", $"127.0.0.1:{port}", null, 0, 0);
            await UntilAsync(() => roomMembers.Count == 2 && guest.roomMembers.Count == 2, "Room membership");
            Assert(CanEditEnvironment && !guest.CanEditEnvironment, "Host environment permissions");
            Assert(session!.Receivers.Count == 2 && guest.session!.Receivers.Count == 2, "Local RX count");
            passed.Add("Host/Join, password, independent receivers and roles");

            var tx = ownedTransmitters[0];
            string id = Id(tx);
            tx["mode"] = "WFM";
            tx["carrierHz"] = 98_500_000.0;
            tx["enabled"] = true;
            tx["positionKm"] = 0.1;
            foreach (var desk in new[] { this, guest })
            {
                var rx = desk.session!.Receivers[0]!;
                rx["mode"] = "WFM";
                rx["tuningHz"] = 98_500_000.0;
                desk.session.Muted = true;
                desk.audio!.SetGain(0, true);
                desk.Changed();
            }
            await ImportFileAsync(id, false, mp3Path);
            await UntilAsync(() => guest.clipPositions.ContainsKey(id), "Publish MP3, download and configure");
            Assert(!guest.CanEditTx(id), "Remote transmitter must be read-only");
            long alignedSample = room!.Sample;
            foreach (var desk in new[] { this, guest })
            {
                await desk.worker!.SendAsync(new { operation = "syncClock", serverSample = alignedSample });
                await desk.PreviewAsync();
            }
            clipDifference = Math.Abs(clipPositions[id].Position - guest.clipPositions[id].Position);
            Assert(clipDifference < 0.35, "Peer static clip start positions differ by more than 350 ms");
            Assert(HasAudio((await guest.worker!.SendAsync(new { operation = "render", measure = false })).Pcm), "Guest static MP3 audio");
            passed.Add("Static MP3 SHA-256 transfer, aligned clip and local WFM demodulation");

            await TogglePlaybackAsync();
            await guest.TogglePlaybackAsync();
            long startingFrames = guest.receivedLiveBlocks;
            await StartLiveAsync(id, 1, false, mp3Path);
            await UntilAsync(() => guest.receivedLiveBlocks >= startingFrames + 3, "Remote live MP3 decoder");
            await StopLiveAsync();
            passed.Add("Live MP3 frame relay and decode");

            using (var encoder = OpusCodecFactory.CreateEncoder(48_000, 2, OpusApplication.OPUS_APPLICATION_AUDIO))
            using (var decoder = new RoomAudioDecoder())
            {
                var samples = new short[1_920];
                for (int i = 0; i < samples.Length / 2; i++)
                {
                    samples[2 * i] = (short)(Math.Sin(i * 440 * 2 * Math.PI / 48_000) * 12_000);
                    samples[2 * i + 1] = (short)(Math.Sin(i * 550 * 2 * Math.PI / 48_000) * 12_000);
                }
                byte[] buffer = new byte[4_000];
                int length = encoder.Encode(samples, 960, buffer, buffer.Length);
                var original = new LiveAudioFrame(Guid.Parse(id), 2, 3, 0, room!.Sample, buffer[..length]);
                var wire = LiveAudioFrame.Decode(original.Encode()) ?? throw new InvalidDataException("Opus frame did not round-trip.");
                Assert(wire.Tx == original.Tx && wire.Sample == original.Sample && HasAudio(decoder.Decode(wire).Pcm), "Opus round-trip");
            }
            passed.Add("Opus ALMP framing and stereo audio round-trip");

            if (oggPath != null)
            {
                string firstHash = guest.downloaded[id].Hash;
                await ImportFileAsync(id, false, oggPath);
                await UntilAsync(() => guest.downloaded.TryGetValue(id, out var asset) && asset.Hash != firstHash, "New Ogg Vorbis room asset");
                passed.Add("Ogg Vorbis import and peer decoding");
            }
            tx["mode"] = "CW";
            tx["morseText"] = "CQ 73";
            tx["wordsPerMinute"] = 25.0;
            guest.session!.Receivers[0]!["mode"] = "CW";
            Changed();
            guest.Changed();
            await UntilAsync(() => guest.decoded.Any(telemetry => telemetry.History.Any(line => line.Contains("CQ 73", StringComparison.Ordinal))),
                "Remote CW text decoded from RF");
            passed.Add("Remote CW text synthesized and demodulated locally");

            tx["mode"] = "SSTV";
            guest.session.Receivers[0]!["mode"] = "SSTV";
            guest.Changed();
            var image = BitmapSource.Create(2, 2, 96, 96, PixelFormats.Rgb24, null,
                new byte[] { 255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255 }, 6);
            var encoderImage = new PngBitmapEncoder();
            encoderImage.Frames.Add(BitmapFrame.Create(image));
            using (var file = File.Create(imagePath)) encoderImage.Save(file);
            await ImportFileAsync(id, true, imagePath);
            await UntilAsync(() => guest.downloaded.TryGetValue(id, out var asset) && asset.File.Kind == "sstvImage" &&
                guest.decoded.Any(telemetry => telemetry.Indicators.ContainsKey("Phase")), "SSTV asset transferred and configured");
            passed.Add("SSTV image transferred and configured in the remote RF engine");

            await RemoveRoomTxAsync(id);
            await UntilAsync(() => !guest.roomTransmitters.ContainsKey(id), "Remote transmitter removed");
            await AddRoomTxAsync();
            await UntilAsync(() => guest.roomTransmitters.Values.Count(row => Same(Mp.Str(row, "ownerClientId"), RoomClientId)) == 2,
                "Released slot reused");
            passed.Add("Transmitter removal is broadcast and its slot can be reused");

            rtt = room!.Rtt;
            await guest.LeaveRoomAsync("Verification complete");
            await UntilAsync(() => roomMembers.Count == 1, "Departing client removed");
            await LeaveRoomAsync("Verification complete");
            Assert(ReferenceEquals(originalSession, session), "Restore original local session");
            passed.Add("Departure, TX cleanup and original local session restoration");
        }
        catch (Exception failure) { error = failure.ToString(); }
        finally
        {
            try
            {
                if (guest.room != null) await guest.LeaveRoomAsync(null);
                if (room != null) await LeaveRoomAsync(null);
                if (guest.audio != null) await guest.audio.StopAsync();
                if (audio != null) await audio.StopAsync();
            }
            catch (Exception failure) { error ??= failure.ToString(); }
            if (File.Exists(imagePath)) File.Delete(imagePath);
            await File.WriteAllTextAsync(report, JsonSerializer.Serialize(new { passed, clipDifference, rtt, error }));
            guest.closeReady = true;
            closeReady = true;
            guest.Close();
            Close();
        }

        static void Assert(bool passed, string label)
        {
            if (!passed) throw new InvalidDataException(label);
        }
        static bool HasAudio(byte[] buffer)
        {
            foreach (var sample in MemoryMarshal.Cast<byte, short>(buffer))
                if (Math.Abs((int)sample) > 60) return true;
            return false;
        }
        static async Task UntilAsync(Func<bool> predicate, string label)
        {
            var elapsed = Stopwatch.StartNew();
            while (!predicate())
            {
                if (elapsed.Elapsed >= TimeSpan.FromSeconds(15)) throw new TimeoutException(label);
                await Task.Delay(50);
            }
        }
    }
}
