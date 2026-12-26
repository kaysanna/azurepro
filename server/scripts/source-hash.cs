using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;

namespace AzureproBuild {
    public static class SourceHashV1 {
        public static string Compute(string root, string[] orderedPaths) {
            var entries = new string[orderedPaths.Length];
            var options = new ParallelOptions { MaxDegreeOfParallelism = Math.Min(8, Environment.ProcessorCount) };
            Parallel.For(0, orderedPaths.Length, options, CreateSha256,
                (int i, ParallelLoopState state, SHA256 sha) => {
                    string relative = orderedPaths[i];
                    if (relative.Length >= 2 && relative[0] == '"' && relative[relative.Length - 1] == '"') return sha;
                    string full = Path.Combine(root, relative);
                    if (!IsFile(full)) return sha;
                    byte[] digest;
                    if (new FileInfo(full).Length <= 32L * 1024 * 1024) {
                        digest = sha.ComputeHash(File.ReadAllBytes(full));
                    } else {
                        using (var input = new FileStream(full, FileMode.Open, FileAccess.Read,
                                FileShare.Read, 1024 * 1024, FileOptions.SequentialScan)) {
                            digest = sha.ComputeHash(input);
                        }
                    }
                    entries[i] = relative + " " + BitConverter.ToString(digest).Replace("-", "");
                    return sha;
                }, sha => sha.Dispose());
            var lines = new StringBuilder();
            using (SHA256 sha = CreateSha256()) {
                foreach (string entry in entries) {
                    if (entry == null) continue;
                    if (lines.Length != 0) lines.Append('\n');
                    lines.Append(entry);
                }
                if (lines.Length == 0) throw new InvalidDataException("No source inputs found for the JP build");
                return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(lines.ToString()))).Replace("-", "");
            }
        }

        private static bool IsFile(string path) {
            try {
                return (File.GetAttributes(path) & FileAttributes.Directory) == 0;
            } catch (FileNotFoundException) {
                return false;
            } catch (DirectoryNotFoundException) {
                return false;
            }
        }

        private static SHA256 CreateSha256() {
            if (Environment.OSVersion.Platform == PlatformID.Win32NT &&
                    typeof(object).Assembly.GetName().Name == "mscorlib") {
                Type provider = typeof(System.Linq.Enumerable).Assembly.GetType(
                    "System.Security.Cryptography.SHA256Cng", true);
                return (SHA256)Activator.CreateInstance(provider);
            }
            return SHA256.Create();
        }
    }
}
