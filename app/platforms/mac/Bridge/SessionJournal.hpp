#pragma once

#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <string>

namespace levelup
{
// Only a confirmed stop or a definitive launch refusal may clear this record.
// A transport timeout is ambiguous. Never retry startGame automatically.
class SessionJournal
{
    std::filesystem::path file;

  public:
    SessionJournal(const std::string& root, int64_t user)
        : file(std::filesystem::path(root) / ("pending-" + std::to_string(user) + ".txt"))
    {
    }
    bool exists() const
    {
        std::error_code ec;
        return std::filesystem::exists(file, ec) || bool(ec);
    }
    std::string game() const
    {
        std::ifstream in(file);
        std::string id;
        std::getline(in, id);
        return id;
    }
    bool reserve(const std::string& id) const
    {
        if (id.empty() || id.find_first_of("\r\n") != std::string::npos)
            return false;
        auto tmp = file.string() + "." + std::to_string(getpid());
        std::ofstream out(tmp, std::ios::trunc);
        out << id;
        out.close();
        // Hard link publishes the complete record only if the destination is absent.
        bool ok = out.good() && link(tmp.c_str(), file.c_str()) == 0;
        unlink(tmp.c_str());
        return ok;
    }
    bool clear(const std::string& id) const { return !id.empty() && game() == id && unlink(file.c_str()) == 0; }
};
}
