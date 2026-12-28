using Ieum.Probe;

Console.OutputEncoding = System.Text.Encoding.UTF8;
switch (args.FirstOrDefault())
{
    case "selftest": return SelfTest.Run(args);
    case "peer": return PeerCommand.Peer(args);
    case "discover": return PeerCommand.Discover(args);
    case "ui": return UiCommand.Run(args);
    case "smooth": return SmoothSim.Print();
    default: Console.Error.WriteLine("쓰는 법: selftest | peer | discover | ui"); return 2;
}
