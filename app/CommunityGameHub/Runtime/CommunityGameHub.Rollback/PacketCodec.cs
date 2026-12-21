using System.Buffers.Binary;

namespace CommunityGameHub.Rollback;

/// <summary>Small versioned wire format. Production transport must authenticate peers and bound packet sizes.</summary>
public static class PacketCodec
{
    private const uint Magic = 0x43474831; // CGH1
    public static byte[] Encode(FrameInput input)
    {
        if (input.Data.Length > 4096) throw new ArgumentOutOfRangeException(nameof(input), "Input payload too large.");
        var packet = new byte[17 + input.Data.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(0, 4), Magic);
        packet[4] = 1;
        BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(5, 4), input.Player);
        BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(9, 4), input.Frame);
        BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(13, 4), input.Data.Length);
        input.Data.CopyTo(packet, 17);
        return packet;
    }

    public static FrameInput Decode(ReadOnlySpan<byte> packet)
    {
        if (packet.Length < 17 || BinaryPrimitives.ReadUInt32LittleEndian(packet[..4]) != Magic || packet[4] != 1)
            throw new InvalidDataException("Invalid or unsupported input packet.");
        int player = BinaryPrimitives.ReadInt32LittleEndian(packet.Slice(5, 4));
        int frame = BinaryPrimitives.ReadInt32LittleEndian(packet.Slice(9, 4));
        int length = BinaryPrimitives.ReadInt32LittleEndian(packet.Slice(13, 4));
        if (length < 0 || length > 4096 || packet.Length != 17 + length)
            throw new InvalidDataException("Invalid input payload length.");
        return new FrameInput(player, frame, packet[17..].ToArray(), false);
    }
}
